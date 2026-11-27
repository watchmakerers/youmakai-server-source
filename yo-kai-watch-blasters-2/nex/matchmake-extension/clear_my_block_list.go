package local_matchmake_extension

import (
	"github.com/PretendoNetwork/nex-go/v2"
	matchmake_extension "github.com/PretendoNetwork/nex-protocols-go/v2/matchmake-extension"
	"github.com/PretendoNetwork/yo-kai-watch-blasters-2/globals"
)

// ClearMyBlockList: YW3 and Blasters call this when going online. Block lists aren't stored, so there is nothing to clear.
// Same approach as PretendoNetwork/yo-kai-watch-blasters.
func ClearMyBlockList(err error, packet nex.PacketInterface, callID uint32) (*nex.RMCMessage, *nex.Error) {
	if err != nil {
		return nil, nex.NewError(nex.ResultCodes.Core.Unknown, err.Error())
	}

	rmcResponse := nex.NewRMCSuccess(globals.SecureEndpoint, nil)
	rmcResponse.ProtocolID = matchmake_extension.ProtocolID
	rmcResponse.MethodID = matchmake_extension.MethodClearMyBlockList
	rmcResponse.CallID = callID

	return rmcResponse, nil
}
