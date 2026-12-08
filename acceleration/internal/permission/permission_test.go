package permission

import (
	"testing"

	"github.com/stretchr/testify/require"
	"github.com/stretchr/testify/suite"

	"github.com/GetStream/Vision-Agents/acceleration/internal/auth"
	"github.com/GetStream/Vision-Agents/acceleration/internal/routing"
)

type PermissionSuite struct {
	suite.Suite
	guestNames []Name
}

func TestPermissionSuite(t *testing.T) {
	suite.Run(t, new(PermissionSuite))
}

func (s *PermissionSuite) SetupTest() {
	s.guestNames = []Name{SessionCreate, SessionRead, SessionList, SessionStop, TurnCreate}
}

func (s *PermissionSuite) TestServerAndAuthenticatedCanDoEverything() {
	for _, kind := range []auth.Kind{auth.KindServer, auth.KindAuthenticated} {
		set := For(kind, routing.Caller{})
		for _, name := range All {
			s.True(set.Can(name), "%s %s", kind, name)
		}
	}
}

func (s *PermissionSuite) TestGuestAndAnonymousCanDoExactlyTheGuestFive() {
	for _, kind := range []auth.Kind{auth.KindGuest, auth.KindAnonymous} {
		set := For(kind, routing.Caller{})
		for _, name := range All {
			s.Equal(s.contains(s.guestNames, name), set.Can(name), "%s %s", kind, name)
		}
		s.False(set.Can(SessionVoice))
	}
}

func (s *PermissionSuite) TestAnUnknownKindCanDoNothing() {
	set := For(auth.Kind("robot"), routing.Caller{})
	s.Empty(set.Line(), "a kind the map does not have is no label of its own")
	for _, name := range All {
		s.False(set.Can(name), string(name))
	}
}

func (s *PermissionSuite) TestForReadsServerSideAsTheBackend() {
	s.True(For(auth.KindGuest, routing.Caller{ServerSide: true}).Can(SessionVoice))
}

func (s *PermissionSuite) TestForReadsARouterMintedGuestAsAGuest() {
	set := For(auth.KindAuthenticated, routing.Caller{Guest: true})
	s.False(set.Can(SessionVoice))
	s.True(set.Can(TurnCreate))
	s.Equal(auth.KindGuest, set.Line())
}

func (s *PermissionSuite) TestMissingNamesOnlyWhatIsMissing() {
	need := []Name{TurnCreate, SessionVoice, SearchRun}
	s.Equal([]Name{SessionVoice, SearchRun}, For(auth.KindGuest, routing.Caller{}).Missing(need))
	s.Nil(For(auth.KindAuthenticated, routing.Caller{}).Missing(need))
}

func (s *PermissionSuite) TestDeniedErrorNamesEachPermission() {
	err := &DeniedError{Missing: []Name{SessionVoice, SearchRun}}
	s.Equal(`the caller does not have the permissions "session.voice", "search.run"`, err.Error())
}

func (s *PermissionSuite) TestOperationsOpenToEveryDeviceNeedNothing() {
	for _, id := range []string{"createGuestUser", "getPrices"} {
		need, ok := Operations[id]
		s.True(ok, id)
		s.NotNil(need, id)
		s.Empty(need, id)
	}
}

func (s *PermissionSuite) TestEveryOperationNeedsOnlyKnownPermissions() {
	for id, need := range Operations {
		for _, name := range need {
			s.True(s.contains(All, name), "%s needs unknown %s", id, name)
		}
	}
	require.Len(s.T(), Operations, 32)
	for id, need := range Variants {
		for _, name := range need {
			s.True(s.contains(All, name), "%s needs unknown %s", id, name)
		}
	}
}

func (s *PermissionSuite) contains(names []Name, name Name) bool {
	for _, n := range names {
		if n == name {
			return true
		}
	}
	return false
}
