# Serial sessions

`hb_session_new_serial(opts, rows, cols, scrollback_lines, reuse)` opens an
existing character terminal using nonblocking raw termios I/O and returns a
normal `hb_session`. Failure returns NULL and preserves errno and the caller's
optional VT ownership. The device path is never passed to a shell.

Settings: 1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200 or 230400 baud;
5–8 data bits; 1/2 stop bits; none/even/odd parity; none/hardware/software flow.
An advisory vnode lock plus TIOCEXCL prevents competing Harbor ownership.
Closing restores the original terminal attributes and releases the descriptor;
the driver may independently set PENDIN during canonical-mode restoration.

Input, output, resizing, events and scrollback use the existing session engine.
Serial resize updates only the local VT, not the physical device. EOF, device
errors and HUP yield EXIT(-1); explicit close yields EXIT(0). No shell is spawned.
The macOS adapter disables command history and local-shell completion and does
not automatically reopen a device on wake or clone its exclusive connection.

Tests use pseudo terminals for 64KiB transfers in both directions at 9600 and
115200, exclusion, resize, attribute restoration and disconnect detection.
Physical USB drivers, electrical configuration and hardware flow control require
actual USB-TTL validation.
