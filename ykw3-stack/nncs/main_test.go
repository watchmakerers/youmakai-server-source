package main

import (
	"encoding/binary"
	"net"
	"testing"
	"time"
)

func TestReplies(t *testing.T) {
	loop := net.IPv4(127, 0, 0, 1)
	open := func() *net.UDPConn { return listen(loop, 0) }
	server, other, alt, client := open(), open(), open(), open()
	defer client.Close()
	go serve(server, loop, other, alt)

	for messageType, want := range map[uint32]*net.UDPConn{1: server, 2: alt, 3: other, 4: server, 5: server, 101: server, 102: other, 103: server} {
		probe := make([]byte, messageLen)
		binary.BigEndian.PutUint32(probe, messageType)
		client.WriteToUDP(probe, server.LocalAddr().(*net.UDPAddr))
		client.SetReadDeadline(time.Now().Add(time.Second))
		buf := make([]byte, 64)
		n, from, err := client.ReadFromUDP(buf)
		if err != nil || n != messageLen {
			t.Fatalf("type %d: %d bytes, %v", messageType, n, err)
		}
		if from.Port != want.LocalAddr().(*net.UDPAddr).Port {
			t.Errorf("type %d answered from port %d", messageType, from.Port)
		}
		me := client.LocalAddr().(*net.UDPAddr)
		if binary.BigEndian.Uint32(buf) != messageType || binary.BigEndian.Uint32(buf[4:]) != uint32(me.Port) ||
			!net.IP(buf[8:12]).Equal(loop) || !net.IP(buf[12:16]).Equal(loop) {
			t.Errorf("type %d: wrong contents % x", messageType, buf[:n])
		}
	}
}

func TestSilence(t *testing.T) {
	loop := net.IPv4(127, 0, 0, 1)
	server, other, client := listen(loop, 0), listen(loop, 0), listen(loop, 0)
	defer client.Close()
	go serve(server, loop, other, nil) // no second address

	probe := func(b []byte) {
		client.WriteToUDP(b, server.LocalAddr().(*net.UDPAddr))
	}
	different := make([]byte, messageLen)
	binary.BigEndian.PutUint32(different, 2)
	probe(different)
	unknown := make([]byte, messageLen)
	binary.BigEndian.PutUint32(unknown, 77)
	probe(unknown)
	probe([]byte{0, 0, 0, 1}) // short
	probe(make([]byte, 200))  // long

	client.SetReadDeadline(time.Now().Add(300 * time.Millisecond))
	if n, _, err := client.ReadFromUDP(make([]byte, 64)); err == nil {
		t.Fatalf("got an answer of %d bytes", n)
	}
}
