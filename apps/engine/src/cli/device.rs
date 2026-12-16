//! A stable random id for this machine, used only to mint its Sotto Cloud trial key. Asking again with the
//! same id gets a fresh key on the same account, so the file is private to the user (0600).

use crate::error::Error;
use crate::providers::cloud::is_device_id;
use std::io::{Read, Write};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};

pub fn device_id(dir: &str) -> Result<String, Error> {
    let path = crate::context::fs::join(&[dir, "device-id"]);
    if let Ok(existing) = std::fs::read_to_string(&path) {
        let existing = crate::js::trim(&existing);
        if is_device_id(existing) {
            return Ok(existing.to_string());
        }
    }
    let id = random_uuid()?;
    std::fs::create_dir_all(dir)?;
    let mut file = std::fs::OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&path)?;
    file.write_all(format!("{id}\n").as_bytes())?;
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?;
    Ok(id)
}

/// `crypto.randomUUID()`: a version 4 UUID from the system's random source.
pub fn random_uuid() -> Result<String, Error> {
    let mut b = [0u8; 16];
    std::fs::File::open("/dev/urandom")?.read_exact(&mut b)?;
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    let hex: String = b.iter().map(|x| format!("{x:02x}")).collect();
    Ok(format!("{}-{}-{}-{}-{}", &hex[..8], &hex[8..12], &hex[12..16], &hex[16..20], &hex[20..]))
}
