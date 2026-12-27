// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

//go:build unix

package yamabiko

import (
	"fmt"
	"net"
	"syscall"
	"time"
)

// androidProtectControl dials an Android VpnService protect Unix socket (abstract
// namespace when prefixed with '@', or filesystem path), passes the socket fd
// via SCM_RIGHTS, and waits for a 1-byte status reply (0 = ok).
func androidProtectControl(path string) func(network, address string, c syscall.RawConn) error {
	return func(network, address string, c syscall.RawConn) error {
		var protectErr error
		err := c.Control(func(fd uintptr) {
			addr := &net.UnixAddr{Name: path, Net: "unix"}
			conn, err := net.DialUnix("unix", nil, addr)
			if err != nil {
				protectErr = fmt.Errorf("protect dial %q: %w", path, err)
				return
			}
			defer conn.Close()
			_ = conn.SetDeadline(time.Now().Add(2 * time.Second))

			oob := syscall.UnixRights(int(fd))
			if _, _, err := conn.WriteMsgUnix([]byte{0}, oob, nil); err != nil {
				protectErr = fmt.Errorf("protect send fd: %w", err)
				return
			}
			var ack [1]byte
			if _, err := conn.Read(ack[:]); err != nil {
				protectErr = fmt.Errorf("protect read ack: %w", err)
				return
			}
			if ack[0] != 0 {
				protectErr = fmt.Errorf("protect rejected fd (status=%d)", ack[0])
			}
		})
		if err != nil {
			return err
		}
		return protectErr
	}
}
