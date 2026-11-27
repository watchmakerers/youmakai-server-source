package globals

import "github.com/PretendoNetwork/nex-go/v2"

// Per-game NEX constants for Yo-kai Watch 3, read from the US release's code.bin (00040000001D6700, CTR-P-ALZE).
// For comparison: YW2 7ab183bb / 0012F800 / 3.6.1, Blasters 49744f0b / 0016C600 / 3.9.1.

// UTF-16 string L"d9ca7b02" at code.bin 0x140ad8, loaded at 0x141684 next to the game server ID.
const AccessKey = "d9ca7b02"

// 0x00191000 (literal at 0x141688 and 0x140aec): Yo-kai Watch 3: Sushi (JP, 0004000000191000).
// Western releases reuse the JP original's ID, like YW2 (0012F800) and Blasters (0016C600).
var GameServerIDs = []string{"00191000"}

// Debug paths in code.bin: CTR_NEX3.10.0-S1110
var LibraryVersion = nex.NewLibraryVersion(3, 10, 0)
