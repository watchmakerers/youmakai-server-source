package local_matchmake_extension

import (
	"github.com/PretendoNetwork/nex-go/v2"
	"github.com/PretendoNetwork/nex-go/v2/types"
	"github.com/PretendoNetwork/nex-protocols-common-go/v2/matchmake-extension/database"
	match_making_types "github.com/PretendoNetwork/nex-protocols-go/v2/match-making/types"
	matchmake_extension "github.com/PretendoNetwork/nex-protocols-go/v2/matchmake-extension"
	"github.com/PretendoNetwork/yo-kai-watch-blasters-2/globals"
)

// The game passes no result range here; return at most this many sessions
const browseNoResultRangeLimit = 100

// BrowseMatchmakeSessionNoHolderNoResultRange: the open matchmake sessions matching a search criteria, returned as a
// plain list of MatchmakeSession (no GatheringHolder) and without a result range. Blasters 2 (NEX 4) calls it when
// looking for games. Same as the common BrowseMatchmakeSession otherwise, including scrubbing session keys and
// passwords from the results.
func BrowseMatchmakeSessionNoHolderNoResultRange(err error, packet nex.PacketInterface, callID uint32, searchCriteria match_making_types.MatchmakeSessionSearchCriteria) (*nex.RMCMessage, *nex.Error) {
	if err != nil {
		globals.Logger.Error(err.Error())
		return nil, nex.NewError(nex.ResultCodes.Core.InvalidArgument, err.Error())
	}

	connection := packet.Sender().(*nex.PRUDPConnection)

	resultRange := types.NewResultRange()
	resultRange.Length = types.NewUInt32(browseNoResultRangeLimit)

	manager := globals.MatchmakingManager
	manager.Mutex.RLock()
	sessions, nexError := database.FindMatchmakeSessionBySearchCriteria(manager, connection, []match_making_types.MatchmakeSessionSearchCriteria{searchCriteria}, resultRange, nil, false)
	manager.Mutex.RUnlock()
	if nexError != nil {
		return nil, nexError
	}

	results := types.NewList[match_making_types.MatchmakeSession]()
	for _, session := range sessions {
		// * Scrap session key, user password and codeword
		session.SessionKey = make([]byte, 0)
		session.UserPassword = ""
		session.CodeWord = types.NewString("")
		results = append(results, session)
	}

	rmcResponseStream := nex.NewByteStreamOut(globals.SecureEndpoint.LibraryVersions(), globals.SecureEndpoint.ByteStreamSettings())
	results.WriteTo(rmcResponseStream)

	rmcResponse := nex.NewRMCSuccess(globals.SecureEndpoint, rmcResponseStream.Bytes())
	rmcResponse.ProtocolID = matchmake_extension.ProtocolID
	rmcResponse.MethodID = matchmake_extension.MethodBrowseMatchmakeSessionNoHolderNoResultRange
	rmcResponse.CallID = callID

	return rmcResponse, nil
}
