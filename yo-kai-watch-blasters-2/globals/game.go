package globals

import "github.com/PretendoNetwork/nex-go/v2"

// Per-game NEX constants for Yo-kai Watch Blasters 2 (JP only: Yo-kai Watch Busters 2), read from the code.bin of
// Sword (CTR-P-BYNJ, 00040000001C9400). Magnum is 00040000001C9C00 (seen in its NASC login); its code.bin hasn't been checked, but it is
// expected to share these values (like the YW2 versions do).
// For comparison: YW2 7ab183bb / 0012F800 / 3.6.1, Blasters 49744f0b / 0016C600 / 3.9.1, YW3 d9ca7b02 / 00191000 / 3.10.0.

// UTF-16 string L"cf2bf677" at code.bin 0xfcc9c and 0x13c6fc, each taken with an ADR (0xfcc4c, 0x13c674).
const AccessKey = "cf2bf677"

// 0x28A75F00: the literal both of those functions load right after the access key (0xfcc58, 0x13c690), the same
// way YW3 loads its game server ID next to its key. Unlike YW3 it is not the JP title ID. Confirmed only by the
// pattern so far: on the first connection the gate logs the console's gameid (a mismatch gives NASC error 152).
var GameServerIDs = []string{"28A75F00"}

// Debug paths in code.bin: CTR_NEX-4_2_0-S1150
var LibraryVersion = nex.NewLibraryVersion(4, 2, 0)
