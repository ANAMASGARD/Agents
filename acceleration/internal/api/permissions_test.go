//go:build integration

package api

import (
	"encoding/json"
	"net/http"
	"testing"

	"github.com/prometheus/client_golang/prometheus/testutil"

	"github.com/GetStream/Vision-Agents/acceleration/internal/api/apierr"
	"github.com/GetStream/Vision-Agents/acceleration/internal/auth"
	"github.com/GetStream/Vision-Agents/acceleration/internal/config"
	"github.com/GetStream/Vision-Agents/acceleration/internal/errcode"
	"github.com/GetStream/Vision-Agents/acceleration/internal/permission"
)

// PermissionsSuite is about what the kind of an end user's device lets it call, with
// ROUTER_PERMISSIONS_MODE=enforce.
type PermissionsSuite struct {
	RouterSuite
}

func TestPermissionsSuite(t *testing.T) {
	runSuite(t, new(PermissionsSuite))
}

func (s *PermissionsSuite) SetupTest() {
	s.useFixture("standard")
}

// A guest has no search.run: without the operation check it would run a paid search at the
// app's cost.
func (s *PermissionsSuite) TestAGuestIsRefusedSearch() {
	status, code, message := s.refusedWith(s.guestClient, http.MethodPost, "/v1/search", SearchRequest{Query: "anything"})

	s.Equal(http.StatusForbidden, status)
	s.Equal(errcode.PermissionDenied, code)
	s.Contains(message, `"search.run"`)
}

// The control: a check that refused every end user would refuse the signed-in one too.
func (s *PermissionsSuite) TestASignedInUserIsRefusedNothing() {
	s.NotEqual(http.StatusForbidden, s.client.do(http.MethodPost, "/v1/search", SearchRequest{Query: "anything"}, nil))
}

// An app that admits anonymous devices gives them the guest's line: refused what a guest is,
// and still let into what is open to every device.
func (s *PermissionsSuite) TestAnAnonymousDeviceGetsTheGuestsAnswers() {
	status, code, message := s.refusedWith(s.anonymousClient, http.MethodPost, "/v1/search", SearchRequest{Query: "anything"})

	s.Equal(http.StatusForbidden, status)
	s.Equal(errcode.PermissionDenied, code)
	s.Contains(message, `"search.run"`)
	s.Equal(http.StatusOK, s.anonymousClient.do(http.MethodGet, "/v1/prices", nil, nil))
}

// A guest this router minted holds a token of kind authenticated: a check that read the
// token's kind alone would let it search.
func (s *PermissionsSuite) TestARouterMintedGuestIsAGuest() {
	var minted GuestUser
	s.Require().Equal(http.StatusCreated, s.anonymousClient.do(http.MethodPost, "/v1/agents/guests", nil, &minted))
	device := s.signedIn(auth.KindAuthenticated, minted.Id, user)

	status, code, _ := s.refusedWith(device, http.MethodPost, "/v1/search", SearchRequest{Query: "anything"})

	s.Equal(http.StatusForbidden, status)
	s.Equal(errcode.PermissionDenied, code)
}

// A server-side operation keeps its own refusal: a device is told the operation is for a
// backend, not that its kind lacks a permission.
func (s *PermissionsSuite) TestAServerSideOperationStillAnswersServerSideOnly() {
	status, code, _ := s.refusedWith(s.guestClient, http.MethodGet, "/v1/agents/configs", nil)

	s.Equal(http.StatusForbidden, status)
	s.Equal(errcode.ServerSideOnly, code)
}

// A request with no credentials is unauthenticated, not refused a permission.
func (s *PermissionsSuite) TestNoCredentialsStayUnauthenticated() {
	status, code, _ := s.refusedWith(s.unauthenticatedClient, http.MethodPost, "/v1/search", SearchRequest{Query: "anything"})

	s.Equal(http.StatusUnauthorized, status)
	s.Equal(apierr.ErrMissingCustomer.Code, code)
}

// The backend acting for a user is the backend: a check that read the user it names as a
// device would refuse it.
func (s *PermissionsSuite) TestTheBackendActingForAUserIsRefusedNothing() {
	acting := s.serverClient.actingFor(s.data.createGuest())

	s.NotEqual(http.StatusForbidden, acting.do(http.MethodPost, "/v1/search", SearchRequest{Query: "anything"}, nil))
}

// The voice socket is served by hand, outside Huma: a check made only in Huma's operations would
// let a guest open it and talk.
func (s *PermissionsSuite) TestAGuestIsRefusedTheVoiceSocketBeforeTheUpgrade() {
	connection, response, err := s.guestClient.dial("/v1/agents/socket")
	if err == nil {
		_ = connection.Close()
	}
	s.Require().Error(err, "the handshake was accepted")
	s.Require().NotNil(response)
	payload, err := readAll(response)
	s.Require().NoError(err)
	var answered ErrorResponse
	s.Require().NoError(json.Unmarshal(payload, &answered), string(payload))

	s.Equal(http.StatusForbidden, response.StatusCode)
	s.Equal(errcode.PermissionDenied, answered.Error.Code)
	s.Contains(answered.Error.Message, `"session.voice"`)
}

// ShadowPermissionsSuite is the permissions suite's router with ROUTER_PERMISSIONS_MODE=shadow.
type ShadowPermissionsSuite struct {
	RouterSuite
}

func TestShadowPermissionsSuite(t *testing.T) {
	runSuite(t, new(ShadowPermissionsSuite))
}

func (s *ShadowPermissionsSuite) SetupSuite() {
	s.permissionsMode = config.PermissionsShadow
	s.RouterSuite.SetupSuite()
}

func (s *ShadowPermissionsSuite) SetupTest() {
	s.useFixture("standard")
}

// Shadow never changes an answer, and still counts the refusal enforce would have made.
func (s *ShadowPermissionsSuite) TestAGuestIsRefusedInShadowOnlyInTheLog() {
	counted := permission.WouldRefuse.WithLabelValues("operation", string(auth.KindGuest), "search")
	before := testutil.ToFloat64(counted)

	s.NotEqual(http.StatusForbidden, s.guestClient.do(http.MethodPost, "/v1/search", SearchRequest{Query: "anything"}, nil))

	s.Equal(1.0, testutil.ToFloat64(counted)-before)
}

// A guest the router minted holds a token of kind authenticated; counted under that kind it would
// hide among signed-in users.
func (s *ShadowPermissionsSuite) TestARouterMintedGuestIsCountedAsAGuest() {
	var minted GuestUser
	s.Require().Equal(http.StatusCreated, s.anonymousClient.do(http.MethodPost, "/v1/agents/guests", nil, &minted))
	device := s.signedIn(auth.KindAuthenticated, minted.Id, user)
	counted := permission.WouldRefuse.WithLabelValues("operation", string(auth.KindGuest), "search")
	before := testutil.ToFloat64(counted)

	s.NotEqual(http.StatusForbidden, device.do(http.MethodPost, "/v1/search", SearchRequest{Query: "anything"}, nil))

	s.Equal(1.0, testutil.ToFloat64(counted)-before)
}
