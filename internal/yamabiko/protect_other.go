// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

//go:build !unix

package yamabiko

import "syscall"

func androidProtectControl(string) func(network, address string, c syscall.RawConn) error {
	return nil
}
