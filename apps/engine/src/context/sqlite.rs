//! One value from a key/value table in a SQLite file, read straight from the file format: no SQLite library,
//! no writes, no locks. Enough for the editors' `state.vscdb` (`ItemTable(key TEXT, value BLOB)`): page 1's
//! schema gives the table's root page, its B-tree is walked for the row whose first column is the key, and
//! the second column comes back, overflow pages and all. Committed frames in the `-wal` file override pages
//! in the main file, as SQLite itself reads them.
//!
//! Bounded: a page budget, a deadline and a size cap on the value. Anything unexpected (another text
//! encoding, a malformed page, a loop) gives None rather than a guess.

use std::collections::{HashMap, HashSet};
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::time::Instant;

/// Pages read before giving up: 64 MB of 4 KB pages.
const MAX_PAGES: usize = 16_384;
/// A WAL bigger than this is not read (its pages would be stale only until the next checkpoint).
const MAX_WAL_BYTES: u64 = 64 * 1024 * 1024;

pub struct Limits {
    pub deadline: Instant,
    /// The largest value returned; longer values give None.
    pub max_value: usize,
}

/// Gets a row's local payload, full payload size and first overflow page; true stops the walk.
type RowVisitor<'v> = dyn FnMut(&mut Db, &[u8], usize, Option<u32>) -> Option<bool> + 'v;

struct Db {
    file: File,
    page_size: usize,
    usable: usize,
    /// Page number → offset of its newest committed copy in the WAL.
    wal: HashMap<u32, u64>,
    wal_file: Option<File>,
    pages_read: usize,
    deadline: Instant,
}

/// The second column of the row in `table` whose first column is the text `key`.
pub fn lookup(path: &str, table: &str, key: &str, limits: &Limits) -> Option<Vec<u8>> {
    let meta = std::fs::metadata(path).ok().filter(|m| m.is_file())?;
    let mut file = File::open(path).ok()?;
    let mut header = [0u8; 100];
    file.read_exact(&mut header).ok()?;
    if &header[..16] != b"SQLite format 3\0" {
        return None;
    }
    let page_size = match u16::from_be_bytes([header[16], header[17]]) {
        1 => 65_536,
        n if n >= 512 && n.is_power_of_two() => usize::from(n),
        _ => return None,
    };
    let usable = page_size.checked_sub(usize::from(header[20]))?;
    // 1 is UTF-8; 0 is an empty file that never set it.
    if !matches!(u32::from_be_bytes([header[56], header[57], header[58], header[59]]), 0 | 1) || meta.len() == 0 {
        return None;
    }
    let wal_path = format!("{path}-wal");
    let (wal, wal_file) = match read_wal(&wal_path, page_size) {
        Some(map) if !map.is_empty() => (map, File::open(&wal_path).ok()),
        _ => (HashMap::new(), None),
    };
    let mut db = Db { file, page_size, usable, wal, wal_file, pages_read: 0, deadline: limits.deadline };
    let root = db.table_root(table)?;
    db.find(root, key.as_bytes(), limits.max_value)
}

impl Db {
    fn page(&mut self, n: u32) -> Option<Vec<u8>> {
        if n == 0 || self.pages_read >= MAX_PAGES || Instant::now() >= self.deadline {
            return None;
        }
        self.pages_read += 1;
        let mut buf = vec![0u8; self.page_size];
        match (self.wal.get(&n), self.wal_file.as_mut()) {
            (Some(&at), Some(wal)) => {
                wal.seek(SeekFrom::Start(at)).ok()?;
                wal.read_exact(&mut buf).ok()?;
            }
            _ => {
                self.file.seek(SeekFrom::Start(u64::from(n - 1) * self.page_size as u64)).ok()?;
                self.file.read_exact(&mut buf).ok()?;
            }
        }
        Some(buf)
    }

    /// The root page of `table`, from the schema table on page 1.
    fn table_root(&mut self, table: &str) -> Option<u32> {
        let mut found = None;
        self.walk(1, &mut |db, payload, size, overflow| {
            let Some(full) = db.payload(payload, size, overflow, 1 << 20) else { return Some(false) };
            let Some(cols) = columns(&full) else { return Some(false) };
            let text = |i: usize| match cols.get(i) {
                Some(Col::Text(t)) => std::str::from_utf8(t).ok(),
                _ => None,
            };
            if text(0) == Some("table") && text(1).is_some_and(|n| n.eq_ignore_ascii_case(table)) {
                if let Some(Col::Int(root)) = cols.get(3) {
                    found = u32::try_from(*root).ok();
                }
                return Some(true);
            }
            Some(false)
        })?;
        found
    }

    fn find(&mut self, root: u32, key: &[u8], max_value: usize) -> Option<Vec<u8>> {
        let mut found = None;
        self.walk(root, &mut |db, local, size, overflow| {
            Some(db.row_matches(local, size, overflow, key, max_value, &mut found).unwrap_or(false))
        })?;
        found
    }

    /// Whether this row is the key's (true stops the walk); its value goes to `found`. None for a row that
    /// can't be read, which is skipped.
    fn row_matches(
        &mut self,
        local: &[u8],
        size: usize,
        overflow: Option<u32>,
        key: &[u8],
        max_value: usize,
        found: &mut Option<Vec<u8>>,
    ) -> Option<bool> {
        let db = self;
        {
            // Check the key from the page itself; only the matching row's overflow is read.
            let (header_len, mut at) = varint(local, 0)?;
            let (key_type, next) = varint(local, at)?;
            at = next;
            let (value_type, _) = varint(local, at)?;
            let key_len = text_len(key_type)?;
            if key_len != key.len() {
                return Some(false);
            }
            let start = usize::try_from(header_len).ok()?;
            let key_here = local.get(start..start + key_len);
            let matches = match key_here {
                Some(k) => k == key,
                None => {
                    let full = db.payload(local, size, overflow, max_value + start + key_len)?;
                    full.get(start..start + key_len)? == key
                }
            };
            if !matches {
                return Some(false);
            }
            let value_len = blob_or_text_len(value_type)?;
            if value_len > max_value {
                return Some(true);
            }
            let full = db.payload(local, size, overflow, start + key_len + value_len)?;
            *found = full.get(start + key_len..start + key_len + value_len).map(<[u8]>::to_vec);
            Some(true)
        }
    }

    /// Visits every row of a table B-tree in order until `visit` returns true. Each row comes as its local
    /// payload, its full payload size and its first overflow page.
    fn walk(&mut self, root: u32, visit: &mut RowVisitor) -> Option<()> {
        let mut stack = vec![root];
        let mut seen = HashSet::new();
        while let Some(n) = stack.pop() {
            if !seen.insert(n) {
                return None;
            }
            let page = self.page(n)?;
            let base = if n == 1 { 100 } else { 0 };
            let kind = *page.get(base)?;
            let cells = usize::from(u16::from_be_bytes([*page.get(base + 3)?, *page.get(base + 4)?]));
            match kind {
                0x05 => {
                    let right = be32(&page, base + 8)?;
                    let mut children = Vec::with_capacity(cells + 1);
                    for i in 0..cells {
                        let ptr = usize::from(u16::from_be_bytes([
                            *page.get(base + 12 + 2 * i)?,
                            *page.get(base + 13 + 2 * i)?,
                        ]));
                        children.push(be32(&page, ptr)?);
                    }
                    children.push(right);
                    // Left to right: the stack pops the first child first.
                    stack.extend(children.into_iter().rev());
                }
                0x0d => {
                    for i in 0..cells {
                        let ptr = usize::from(u16::from_be_bytes([
                            *page.get(base + 8 + 2 * i)?,
                            *page.get(base + 9 + 2 * i)?,
                        ]));
                        let (size, at) = varint(&page, ptr)?;
                        let (_rowid, at) = varint(&page, at)?;
                        let size = usize::try_from(size).ok()?;
                        let local = self.local_size(size);
                        let payload = page.get(at..at + local)?;
                        let overflow = if local < size { Some(be32(&page, at + local)?) } else { None };
                        if visit(self, payload, size, overflow)? {
                            return Some(());
                        }
                    }
                }
                _ => return None,
            }
        }
        Some(())
    }

    /// How much of a table-leaf payload sits on the page (the file format's formula).
    fn local_size(&self, size: usize) -> usize {
        let u = self.usable;
        let x = u - 35;
        if size <= x {
            return size;
        }
        let m = ((u - 12) * 32 / 255) - 23;
        let k = m + (size - m) % (u - 4);
        if k <= x { k } else { m }
    }

    /// The first `want` bytes of a payload (all of it at most), following its overflow chain.
    fn payload(&mut self, local: &[u8], size: usize, overflow: Option<u32>, want: usize) -> Option<Vec<u8>> {
        let want = want.min(size);
        let mut out = local[..local.len().min(want)].to_vec();
        let mut next = overflow;
        let mut seen = HashSet::new();
        while out.len() < want {
            let n = next?;
            if !seen.insert(n) {
                return None;
            }
            let page = self.page(n)?;
            next = Some(be32(&page, 0)?).filter(|n| *n != 0);
            let chunk = page.get(4..self.usable)?;
            out.extend_from_slice(&chunk[..chunk.len().min(want - out.len())]);
        }
        Some(out)
    }
}

/// Committed WAL frames whose salts and checksums hold, newest copy of each page last.
fn read_wal(path: &str, page_size: usize) -> Option<HashMap<u32, u64>> {
    let meta = std::fs::metadata(path).ok().filter(|m| m.is_file())?;
    if meta.len() < 32 || meta.len() > MAX_WAL_BYTES {
        return None;
    }
    let mut bytes = Vec::new();
    File::open(path).ok()?.read_to_end(&mut bytes).ok()?;
    let magic = be32(&bytes, 0)?;
    let big = match magic {
        0x377f0682 => false,
        0x377f0683 => true,
        _ => return None,
    };
    if be32(&bytes, 8)? as usize != page_size {
        return None;
    }
    let (salt1, salt2) = (be32(&bytes, 16)?, be32(&bytes, 20)?);
    let (mut s0, mut s1) = checksum(&bytes[..24], big, 0, 0);
    if (s0, s1) != (be32(&bytes, 24)?, be32(&bytes, 28)?) {
        return None;
    }
    let mut committed = HashMap::new();
    let mut pending: Vec<(u32, u64)> = Vec::new();
    let frame = 24 + page_size;
    let mut at = 32;
    while at + frame <= bytes.len() {
        let h = &bytes[at..at + 24];
        if be32(h, 8)? != salt1 || be32(h, 12)? != salt2 {
            break;
        }
        (s0, s1) = checksum(&h[..8], big, s0, s1);
        (s0, s1) = checksum(&bytes[at + 24..at + frame], big, s0, s1);
        if (s0, s1) != (be32(h, 16)?, be32(h, 20)?) {
            break;
        }
        pending.push((be32(h, 0)?, (at + 24) as u64));
        if be32(h, 4)? != 0 {
            committed.extend(pending.drain(..));
        }
        at += frame;
    }
    Some(committed)
}

fn checksum(data: &[u8], big: bool, mut s0: u32, mut s1: u32) -> (u32, u32) {
    let word = |b: &[u8]| {
        let a = [b[0], b[1], b[2], b[3]];
        if big { u32::from_be_bytes(a) } else { u32::from_le_bytes(a) }
    };
    for chunk in data.as_chunks::<8>().0 {
        s0 = s0.wrapping_add(word(&chunk[..4])).wrapping_add(s1);
        s1 = s1.wrapping_add(word(&chunk[4..])).wrapping_add(s0);
    }
    (s0, s1)
}

fn be32(b: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_be_bytes(b.get(at..at + 4)?.try_into().ok()?))
}

/// A SQLite varint at `at`: the value and the offset after it.
fn varint(b: &[u8], at: usize) -> Option<(u64, usize)> {
    let mut v: u64 = 0;
    for i in 0..9 {
        let byte = *b.get(at + i)?;
        if i == 8 {
            return Some(((v << 8) | u64::from(byte), at + 9));
        }
        v = (v << 7) | u64::from(byte & 0x7f);
        if byte & 0x80 == 0 {
            return Some((v, at + i + 1));
        }
    }
    None
}

fn text_len(serial: u64) -> Option<usize> {
    (serial >= 13 && serial % 2 == 1).then(|| ((serial - 13) / 2) as usize)
}

fn blob_or_text_len(serial: u64) -> Option<usize> {
    match serial {
        s if s >= 12 => Some(((s - 12) / 2) as usize),
        _ => None,
    }
}

enum Col<'a> {
    Int(i64),
    Text(&'a [u8]),
    /// NULL, a float or a blob: nothing the schema lookup reads.
    Other,
}

/// A whole record's columns.
fn columns(record: &[u8]) -> Option<Vec<Col<'_>>> {
    let (header_len, mut at) = varint(record, 0)?;
    let header_len = usize::try_from(header_len).ok()?;
    let mut types = Vec::new();
    while at < header_len {
        let (t, next) = varint(record, at)?;
        types.push(t);
        at = next;
    }
    let mut body = header_len;
    let mut out = Vec::with_capacity(types.len());
    for t in types {
        let int = |n: usize, body: usize| -> Option<i64> {
            let bytes = record.get(body..body + n)?;
            let mut v: i64 = if bytes.first().is_some_and(|b| b & 0x80 != 0) { -1 } else { 0 };
            for b in bytes {
                v = (v << 8) | i64::from(*b);
            }
            Some(v)
        };
        let (col, len) = match t {
            0 => (Col::Other, 0),
            1..=4 => (Col::Int(int(t as usize, body)?), t as usize),
            5 => (Col::Int(int(6, body)?), 6),
            6 => (Col::Int(int(8, body)?), 8),
            7 => (Col::Other, 8),
            8 => (Col::Int(0), 0),
            9 => (Col::Int(1), 0),
            10 | 11 => return None,
            t if t % 2 == 0 => {
                let n = ((t - 12) / 2) as usize;
                record.get(body..body + n)?;
                (Col::Other, n)
            }
            t => {
                let n = ((t - 13) / 2) as usize;
                (Col::Text(record.get(body..body + n)?), n)
            }
        };
        body += len;
        out.push(col);
    }
    Some(out)
}

#[cfg(test)]
#[path = "sqlite_tests.rs"]
mod tests;
