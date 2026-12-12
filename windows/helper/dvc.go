package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"io"
)

const dvcMax = 65536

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
	case 16:
		if len(payload) == 0 || len(payload) > dvcMax {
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
	aliases, err := helperFrame(16, []byte(catalog))
	if err != nil {
		return err
	}
	hello, _ := helperFrame(1, nil)
	for i, frame := range [][]byte{hello, aliases} {
		n, err := channel.Write(frame)
		if err != nil {
			return err
		}
		if n != len(frame) {
			return io.ErrShortWrite
		}
		var reply [12]byte
		if _, err := io.ReadFull(channel, reply[:]); err != nil {
			return err
		}
		expected, _ := helperFrame(byte(2+i), nil)
		if !bytes.Equal(expected, reply[:]) {
			return errors.New("invalid HarborHelper reply")
		}
	}
	return nil
}
