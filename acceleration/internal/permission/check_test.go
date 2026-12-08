package permission

import (
	"testing"

	"github.com/prometheus/client_golang/prometheus/testutil"
	"github.com/stretchr/testify/suite"

	"github.com/GetStream/Vision-Agents/acceleration/internal/auth"
	"github.com/GetStream/Vision-Agents/acceleration/internal/config"
	"github.com/GetStream/Vision-Agents/acceleration/internal/routing"
)

type CheckSuite struct {
	suite.Suite
	guest, user Set
	// every is a session with each feature on.
	every Features
}

func TestCheckSuite(t *testing.T) {
	suite.Run(t, new(CheckSuite))
}

func (s *CheckSuite) SetupTest() {
	s.guest = For(auth.KindGuest, routing.Caller{})
	s.user = For(auth.KindAuthenticated, routing.Caller{})
	s.every = Features{
		Voice: true, Video: true, Incognito: true, Navigate: true, Memory: true, Tools: true,
		Connectors: true, Search: true, Scheduling: true,
	}
}

func (s *CheckSuite) counted(check string, name string) float64 {
	return testutil.ToFloat64(WouldRefuse.WithLabelValues(check, string(auth.KindGuest), name))
}

// Catches a feature moved from refused to dropped, or one left out: the refusal names each in order.
func (s *CheckSuite) TestEnforceRefusesAGuestEachRequiredFeatureInOrder() {
	result := CheckSession(config.PermissionsEnforce, s.guest, s.every, nil)

	s.Equal([]Name{SessionVoice, SessionVideo, SessionIncognito, SessionNavigate, SessionMemory,
		SessionTools, SessionConnectors}, result.Missing)
	s.Equal(&DeniedError{Missing: result.Missing}, result.Err())
}

// Catches search or scheduling refused instead of taken out, or taken out unsorted.
func (s *CheckSuite) TestEnforceDropsSearchAndSchedulingSorted() {
	result := CheckSession(config.PermissionsEnforce, s.guest, Features{Search: true, Scheduling: true}, nil)

	s.NoError(result.Err())
	s.Equal([]Name{SearchRun, TaskManage}, result.Drop())
}

// Catches a feature that is off being dropped or refused anyway.
func (s *CheckSuite) TestAFeatureThatIsOffIsNeitherDroppedNorRefused() {
	result := CheckSession(config.PermissionsEnforce, s.guest, Features{Scheduling: true}, nil)

	s.Equal([]Name{TaskManage}, result.Drop())
	s.Nil(result.Missing)
}

// Catches a carry-on asked again for what the session it carries on already used.
func (s *CheckSuite) TestInheritedPermissionsAreNotAskedForAgain() {
	result := CheckSession(config.PermissionsEnforce, s.guest, Features{Voice: true, Tools: true, Search: true},
		[]Name{SessionVoice, SearchRun})

	s.Equal([]Name{SessionTools}, result.Missing)
	s.Nil(result.Drop())
}

// Catches a caller with every permission losing a feature.
func (s *CheckSuite) TestASignedInUserKeepsEveryFeature() {
	result := CheckSession(config.PermissionsEnforce, s.user, s.every, nil)

	s.NoError(result.Err())
	s.Nil(result.Drop())
}

// Catches off still refusing, dropping or counting.
func (s *CheckSuite) TestOffChecksNothing() {
	before := s.counted("session", string(SessionVoice))

	result := CheckSession(config.PermissionsOff, s.guest, s.every, nil)

	s.Equal(SessionResult{}, result)
	s.Equal(before, s.counted("session", string(SessionVoice)))
}

// Catches shadow refusing or dropping, or not saying and counting what enforce would.
func (s *CheckSuite) TestShadowRefusesAndDropsNothingButCountsIt() {
	voice, search := s.counted("session", string(SessionVoice)), s.counted("session", string(SearchRun))

	result := CheckSession(config.PermissionsShadow, s.guest, Features{Voice: true, Search: true}, nil)

	s.NoError(result.Err())
	s.Nil(result.Drop())
	s.True(result.Shadow)
	s.Equal([]Name{SessionVoice}, result.Missing)
	s.Equal([]Name{SearchRun}, result.Dropped)
	s.Equal(1.0, s.counted("session", string(SessionVoice))-voice)
	s.Equal(1.0, s.counted("session", string(SearchRun))-search)
}

// Catches shadow counting a feature the session does not have.
func (s *CheckSuite) TestShadowCountsNoFeatureThatIsOff() {
	search := s.counted("session", string(SearchRun))

	result := CheckSession(config.PermissionsShadow, s.guest, Features{}, nil)

	s.False(result.Shadow)
	s.Equal(search, s.counted("session", string(SearchRun)))
}

// Catches Uses forgetting a dropped feature, so a carry-on would be asked for it again.
func (s *CheckSuite) TestUsesNamesRefusedAndDroppedFeatures() {
	s.Equal([]Name{SessionVoice, SearchRun}, Features{Voice: true, Search: true}.Uses())
	s.Nil(Features{}.Uses())
}

// Catches enforce admitting an operation the guest may not call.
func (s *CheckSuite) TestEnforceRefusesAnOperationWithMissingPermissions() {
	result := CheckOperation(config.PermissionsEnforce, s.guest, "search")

	s.Equal(OperationResult{Listed: true, Missing: []Name{SearchRun}, Refuse: true}, result)
}

// Catches an operation Operations does not name being admitted.
func (s *CheckSuite) TestEnforceRefusesAnUnlistedOperation() {
	result := CheckOperation(config.PermissionsEnforce, s.user, "deleteAgent")

	s.Equal(OperationResult{Refuse: true}, result)
}

// Catches an operation refused to a caller that has what it needs.
func (s *CheckSuite) TestEnforceAdmitsAnOperationTheCallerMayCall() {
	s.Equal(OperationResult{Listed: true}, CheckOperation(config.PermissionsEnforce, s.guest, "createSession"))
}

// Catches shadow refusing an operation, or not counting it.
func (s *CheckSuite) TestShadowAdmitsAnOperationButCountsIt() {
	before := s.counted("operation", "search")

	result := CheckOperation(config.PermissionsShadow, s.guest, "search")

	s.False(result.Refuse)
	s.True(result.Shadow)
	s.Equal(1.0, s.counted("operation", "search")-before)
}

// Catches off refusing or counting an operation.
func (s *CheckSuite) TestOffRefusesNoOperation() {
	before := s.counted("operation", "deleteAgent")

	s.Equal(OperationResult{}, CheckOperation(config.PermissionsOff, s.guest, "deleteAgent"))
	s.Equal(before, s.counted("operation", "deleteAgent"))
}
