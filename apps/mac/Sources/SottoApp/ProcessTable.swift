import Darwin
import Foundation
import SottoKit

/// Reads the process table, working directories and tty activity (sysctl + libproc). No privileges needed
/// for the user's own processes; nothing here is written or sent anywhere.
enum ProcessTable {
    /// Every process, via sysctl(KERN_PROC_ALL). Arguments are read only for interpreter processes, where
    /// the agent is in argv (`node …/claude-code/cli.js`).
    static func snapshot() -> [ProcessEntry] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        // Processes can start between the two calls; leave room.
        var capacity = size / stride + 32
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
        size = capacity * stride
        guard sysctl(&mib, u_int(mib.count), &procs, &size, nil, 0) == 0 else { return [] }
        capacity = size / stride
        return procs.prefix(capacity).map { p in
            let name = withUnsafeBytes(of: p.kp_proc.p_comm) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            let tdev = p.kp_eproc.e_tdev
            let pid = p.kp_proc.p_pid
            let interpreted = ["node", "bun", "deno", "python", "python3"].contains(name.lowercased())
            return ProcessEntry(pid: pid, ppid: p.kp_eproc.e_ppid, pgid: p.kp_eproc.e_pgid, tpgid: p.kp_eproc.e_tpgid,
                                tty: tdev == -1 ? nil : tdev, name: name,
                                arguments: interpreted ? arguments(pid: pid) : [])
        }
    }

    /// argv via sysctl(KERN_PROCARGS2): an Int32 argc, the exec path, NUL padding, then argc strings.
    static func arguments(pid: Int32) -> [String] {
        var argmaxMib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var argmax: Int32 = 0
        var argmaxSize = MemoryLayout<Int32>.size
        guard sysctl(&argmaxMib, 2, &argmax, &argmaxSize, nil, 0) == 0, argmax > 0 else { return [] }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var buffer = [UInt8](repeating: 0, count: Int(argmax))
        var size = Int(argmax)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var i = MemoryLayout<Int32>.size
        while i < size, buffer[i] != 0 { i += 1 } // exec path
        while i < size, buffer[i] == 0 { i += 1 } // padding
        var args: [String] = []
        while i < size, args.count < Int(argc) {
            let start = i
            while i < size, buffer[i] != 0 { i += 1 }
            args.append(String(decoding: buffer[start..<i], as: UTF8.self))
            i += 1
        }
        return args
    }

    /// The process's current directory, via proc_pidinfo(PROC_PIDVNODEPATHINFO).
    static func cwd(pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }

    /// When each tty last saw activity: the device node's access time. The tab typed into last wins.
    static func lastInput(ttys: [Int32]) -> [Int32: Double] {
        var out: [Int32: Double] = [:]
        for tty in ttys {
            guard let name = devname(dev_t(tty), mode_t(S_IFCHR)) else { continue }
            var st = stat()
            guard stat("/dev/" + String(cString: name), &st) == 0 else { continue }
            out[tty] = Double(st.st_atimespec.tv_sec) + Double(st.st_atimespec.tv_nsec) / 1e9
        }
        return out
    }
}
