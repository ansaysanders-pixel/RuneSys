pub struct FileGuard {
    pub id: u64,
}

impl Drop for FileGuard {
    fn drop(&mut self) {
        if self.id == 1 {
            // LIFO check: g2 must already have dropped before g1!
            if std::fs::exists("build/m5_drop_2.txt") {
                std::fs::write("build/m5_drop_1.txt", "lifo-ok");
            }
        } else if self.id == 2 {
            // g1 must NOT have dropped yet when g2 drops!
            if !std::fs::exists("build/m5_drop_1.txt") {
                std::fs::write("build/m5_drop_2.txt", "second-first");
            }
        } else if self.id == 3 {
            std::fs::write("build/m5_drop_3.txt", "explicit");
        }
    }
}

pub fn compiler_core_m5_demo() -> u64 {
    // Clean any stale probe files
    std::fs::remove_file("build/m5_drop_1.txt");
    std::fs::remove_file("build/m5_drop_2.txt");
    std::fs::remove_file("build/m5_drop_3.txt");

    // 1. Automatic Scope-Exit RAII Drop (LIFO) + Explicit drop(x) (no double-drop)
    {
        let g1 = FileGuard { id: 1 };
        let g2 = FileGuard { id: 2 };
        let g3 = FileGuard { id: 3 };

        drop(g3);
        if !std::fs::exists("build/m5_drop_3.txt") {
            return 101;
        }
        if std::fs::exists("build/m5_drop_1.txt") || std::fs::exists("build/m5_drop_2.txt") {
            return 102;
        }
        // Remove marker 3 before scope exit to prove g3 is NOT double-dropped at '}'
        std::fs::remove_file("build/m5_drop_3.txt");
        let _ = g1.id + g2.id;
    }

    // After inner scope exit: g2 dropped first, then g1 dropped, and g3 did NOT double-drop
    if std::fs::exists("build/m5_drop_3.txt") {
        return 103;
    }
    if !std::fs::exists("build/m5_drop_2.txt") || !std::fs::exists("build/m5_drop_1.txt") {
        return 104;
    }
    std::fs::remove_file("build/m5_drop_1.txt");
    std::fs::remove_file("build/m5_drop_2.txt");

    // 2. Real Win32 Winsock2 Native TCP Loopback Echo + CreateThread OS Thread Spawn & Join
    let listener = std::net::tcp_listen(0);
    let port = std::net::tcp_local_port(listener);
    if port == 0 {
        std::net::tcp_close(listener);
        return 105;
    }

    let worker = std::thread::spawn_tcp_echo(listener);
    let client = std::net::tcp_connect(port);
    let sent = std::net::tcp_send(client, "Hello-WinSock2!");
    if sent != 15 {
        std::net::tcp_close(client);
        std::net::tcp_close(listener);
        return 106;
    }

    let reply = std::net::tcp_recv_string(client);
    std::net::tcp_close(client);
    let echoed = std::thread::join(worker);
    std::net::tcp_close(listener);

    if reply.len() != 15 || reply.byte_at(0) != 72 || reply.byte_at(14) != 33 || echoed != 15 {
        return 107;
    }

    42
}
