package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"io"
	"strings"
)

const dvcMax = 65536
const catalogMax = 8 * 1024 * 1024

func copyReply(p, buf []byte) (int, error) {
	if len(buf) != 20 || binary.LittleEndian.Uint32(buf[:4]) != 12 || binary.LittleEndian.Uint32(buf[4:8])&3 != 3 || len(p) < 12 {
		return 0, errors.New("missing or invalid Helper acknowledgement")
	}
	return copy(p, buf[8:]), nil
}

func helperFrame(kind byte, payload []byte) ([]byte, error) {
	switch kind {
	case 1, 2, 3:
		if len(payload) != 0 {
			return nil, errors.New("unexpected control payload")
		}
	case 16, 17:
		if len(payload) == 0 || len(payload) > dvcMax || (kind == 17 && len(payload) <= 8) {
			return nil, errors.New("invalid alias payload size")
		}
	default:
		return nil, errors.New("unknown helper message")
	}
	header := []byte{'H', 'D', 'V', 'C', 1, 1, kind, 0, 0, 0, 0, 0}
	binary.LittleEndian.PutUint32(header[8:], uint32(len(payload)))
	return append(header, payload...), nil
}

func sendCatalog(channel io.ReadWriter, catalog string) error {
	chunked := strings.HasPrefix(catalog, "HarborRemoteApps/2 ")
	if len(catalog) == 0 || len(catalog) > catalogMax || (!chunked && len(catalog) > dvcMax) {
		return errors.New("invalid catalog size")
	}
	send := func(kind byte, data []byte) error {
		frame, err := helperFrame(kind, data)
		if err != nil {
			return err
		}
		n, err := channel.Write(frame)
		if err != nil {
			return err
		}
		if n != len(frame) {
			return io.ErrShortWrite
		}
		return nil
	}
	expect := func(kind byte) error {
		var reply [12]byte
		if _, err := io.ReadFull(channel, reply[:]); err != nil {
			return err
		}
		expected, _ := helperFrame(kind, nil)
		if !bytes.Equal(expected, reply[:]) {
			return errors.New("invalid HarborHelper reply")
		}
		return nil
	}
	if err := send(1, nil); err != nil {
		return err
	}
	if err := expect(2); err != nil {
		return err
	}
	if chunked {
		for start := 0; start < len(catalog); start += dvcMax - 8 {
			end := min(start+dvcMax-8, len(catalog))
			part := make([]byte, 8+end-start)
			binary.LittleEndian.PutUint32(part, uint32(len(catalog)))
			binary.LittleEndian.PutUint32(part[4:], uint32(start))
			copy(part[8:], catalog[start:end])
			if err := send(17, part); err != nil {
				return err
			}
		}
	} else if err := send(16, []byte(catalog)); err != nil {
		return err
	}
	return expect(3)
}
