// nncs is a NAT check server: a 3DS sends it small UDP probes to find out how its router behaves before it tries a
// peer-to-peer connection. It stands in for nncs1/nncs2.app.nintendowifi.net.
//
// Messages are 16 bytes, big endian: type, external port, external IP, server IP. The server fills in the sender's
// address as it sees it and its own address, and answers from the socket the type asks for.
//
// With one public address (the usual case here) the "different IP" probe (type 2) is not answered unless
// NNCS_ALT_IP gives a second one: staying silent makes the console assume a stricter router, which is the safe
// mistake. Answering from the same address would claim the router is more open than it was shown to be.
package main

import (
	"encoding/binary"
	"log"
	"net"
	"os"
)

const (
	primaryPort   = 10025
	secondaryPort = 10125
	otherPort     = 10225 // source of the "different port" answers
	altPort       = 10325 // source of the "different IP" answers, on NNCS_ALT_IP
	messageLen    = 16
)

// from says which socket answers a probe.
type from int

const (
	nobody from = iota
	sameSocket
	differentPort
	differentIP
)

func answerFrom(messageType uint32) from {
	switch messageType {
	case 1, 4, 5, 101, 103:
		return sameSocket
	case 2:
		return differentIP
	case 3, 102:
		return differentPort
	}
	return nobody
}

// reply builds the answer to a probe: the same type, the sender's address and port, and the server's address.
func reply(probe []byte, sender *net.UDPAddr, serverIP net.IP) []byte {
	out := make([]byte, messageLen)
	copy(out, probe[:4])
	binary.BigEndian.PutUint32(out[4:], uint32(sender.Port))
	copy(out[8:12], sender.IP.To4())
	copy(out[12:16], serverIP.To4()) // stays zero when listening on every address
	return out
}

func listen(ip net.IP, port int) *net.UDPConn {
	conn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: ip, Port: port})
	if err != nil {
		log.Fatal(err)
	}
	return conn
}

func serve(conn *net.UDPConn, serverIP net.IP, other, alt *net.UDPConn) {
	buf := make([]byte, 1500)
	for {
		n, sender, err := conn.ReadFromUDP(buf)
		if err != nil {
			log.Print(err)
			continue
		}
		// Only well-formed probes, and every answer is the size of the probe: nothing to amplify
		if n != messageLen || sender.IP.To4() == nil {
			continue
		}
		var out *net.UDPConn
		switch answerFrom(binary.BigEndian.Uint32(buf)) {
		case sameSocket:
			out = conn
		case differentPort:
			out = other
		case differentIP:
			out = alt
		}
		if out == nil {
			continue
		}
		if _, err := out.WriteToUDP(reply(buf[:n], sender, serverIP), sender); err != nil {
			log.Print(err)
		}
	}
}

func parseIP(name string) net.IP {
	v := os.Getenv(name)
	if v == "" {
		return nil
	}
	ip := net.ParseIP(v).To4()
	if ip == nil {
		log.Fatalf("%s: %q is not an IPv4 address", name, v)
	}
	return ip
}

func main() {
	bind := parseIP("NNCS_BIND")
	if bind == nil {
		bind = net.IPv4zero
	}
	var alt *net.UDPConn
	if ip := parseIP("NNCS_ALT_IP"); ip != nil {
		alt = listen(ip, altPort)
	}
	primary, secondary, other := listen(bind, primaryPort), listen(bind, secondaryPort), listen(bind, otherPort)
	log.Printf("NAT check server on %s, UDP %d and %d (other-port answers from %d)", bind, primaryPort, secondaryPort, otherPort)
	go serve(secondary, bind, other, alt)
	serve(primary, bind, other, alt)
}
