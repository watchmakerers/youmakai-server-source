package local_matchmake_extension

import (
	"github.com/PretendoNetwork/nex-go/v2"
	"github.com/PretendoNetwork/nex-go/v2/types"
	"github.com/PretendoNetwork/nex-protocols-common-go/v2/matchmake-extension/database"
	match_making_types "github.com/PretendoNetwork/nex-protocols-go/v2/match-making/types"
	matchmake_extension "github.com/PretendoNetwork/nex-protocols-go/v2/matchmake-extension"
	"github.com/PretendoNetwork/yo-kai-watch-blasters-2/globals"
)

// FindMatchmakeSessionByParticipant: the matchmake sessions the given players are in. Blasters 2 (NEX 4) calls it
// right after logging in. Not in nex-protocols-common-go yet; it is GetPlayingSession with a different result type,
// so this reuses the common GetPlayingSession query. ResultOptions and the block list are not applied yet.
func FindMatchmakeSessionByParticipant(err error, packet nex.PacketInterface, callID uint32, param match_making_types.FindMatchmakeSessionByParticipantParam) (*nex.RMCMessage, *nex.Error) {
	if err != nil {
		globals.Logger.Error(err.Error())
		return nil, nex.NewError(nex.ResultCodes.Core.InvalidArgument, err.Error())
	}

	if len(param.PrincipalIDList) > 300 { // * MAX_PRINCIPALID_SIZE_TO_FIND_MATCHMAKE_SESSION
		return nil, nex.NewError(nex.ResultCodes.Core.InvalidArgument, "PrincipalIDList is bigger than MAX_PRINCIPALID_SIZE_TO_FIND_MATCHMAKE_SESSION")
	}

	manager := globals.MatchmakingManager
	manager.Mutex.RLock()
	playingSessions, nexError := database.GetPlayingSession(manager, param.PrincipalIDList)
	manager.Mutex.RUnlock()
	if nexError != nil {
		return nil, nexError
	}

	results := types.NewList[match_making_types.FindMatchmakeSessionByParticipantResult]()
	for _, playingSession := range playingSessions {
		session, ok := playingSession.Gathering.Object.(match_making_types.MatchmakeSession)
		if !ok {
			continue
		}

		// * Never hand out another session's codeword
		session.CodeWord = types.NewString("")

		result := match_making_types.NewFindMatchmakeSessionByParticipantResult()
		result.PrincipalID = playingSession.PrincipalID
		result.Session = session
		results = append(results, result)
	}

	rmcResponseStream := nex.NewByteStreamOut(globals.SecureEndpoint.LibraryVersions(), globals.SecureEndpoint.ByteStreamSettings())
	results.WriteTo(rmcResponseStream)

	rmcResponse := nex.NewRMCSuccess(globals.SecureEndpoint, rmcResponseStream.Bytes())
	rmcResponse.ProtocolID = matchmake_extension.ProtocolID
	rmcResponse.MethodID = matchmake_extension.MethodFindMatchmakeSessionByParticipant
	rmcResponse.CallID = callID

	return rmcResponse, nil
}
