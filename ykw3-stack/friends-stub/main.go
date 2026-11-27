// friends-stub: minimal implementation of Pretendo's friends gRPC service.
//
// The YW3 game server only calls GetUserFriendPIDs (for friend-only matchmaking).
// On a private server everyone registered is treated as everyone else's friend,
// so this returns every other PID in the account server's nexaccounts collection
// that has been verified by the gate (gate_verified: true).
package main

import (
	"context"
	"log"
	"net"
	"os"

	pbfriends "github.com/PretendoNetwork/grpc/go/friends"
	"go.mongodb.org/mongo-driver/v2/bson"
	"go.mongodb.org/mongo-driver/v2/mongo"
	"go.mongodb.org/mongo-driver/v2/mongo/options"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"
)

type server struct {
	pbfriends.UnimplementedFriendsServer
	accounts *mongo.Collection
	apiKey   string
}

func (s *server) GetUserFriendPIDs(ctx context.Context, req *pbfriends.GetUserFriendPIDsRequest) (*pbfriends.GetUserFriendPIDsResponse, error) {
	if s.apiKey != "" {
		md, _ := metadata.FromIncomingContext(ctx)
		if keys := md.Get("x-api-key"); len(keys) == 0 || keys[0] != s.apiKey {
			return nil, status.Error(codes.Unauthenticated, "bad api key")
		}
	}

	filter := bson.M{"gate_verified": true, "pid": bson.M{"$ne": req.Pid}}
	cur, err := s.accounts.Find(ctx, filter, options.Find().SetProjection(bson.M{"pid": 1}))
	if err != nil {
		return nil, status.Error(codes.Internal, err.Error())
	}
	var docs []struct {
		PID uint32 `bson:"pid"`
	}
	if err := cur.All(ctx, &docs); err != nil {
		return nil, status.Error(codes.Internal, err.Error())
	}

	pids := make([]uint32, 0, len(docs))
	for _, d := range docs {
		pids = append(pids, d.PID)
	}
	return &pbfriends.GetUserFriendPIDsResponse{Pids: pids}, nil
}

func main() {
	client, err := mongo.Connect(options.Client().ApplyURI(os.Getenv("MONGO_URI")))
	if err != nil {
		log.Fatal(err)
	}
	lis, err := net.Listen("tcp", ":"+os.Getenv("FRIENDS_GRPC_PORT"))
	if err != nil {
		log.Fatal(err)
	}
	g := grpc.NewServer()
	pbfriends.RegisterFriendsServer(g, &server{
		accounts: client.Database(os.Getenv("MONGO_DB")).Collection("nexaccounts"),
		apiKey:   os.Getenv("FRIENDS_GRPC_API_KEY"),
	})
	log.Printf("friends-stub listening on %s", lis.Addr())
	log.Fatal(g.Serve(lis))
}
