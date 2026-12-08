package permission

import (
	"slices"

	"github.com/GetStream/Vision-Agents/acceleration/internal/config"
)

// Features are what a session has that a permission guards.
type Features struct {
	Voice, Video, Incognito, Navigate, Memory, Tools, Connectors bool
	// Search and Scheduling are turned on by the agent config, so a caller without their
	// permission gets a session without them and is not refused. To refuse instead, move them to
	// required.
	Search, Scheduling bool
}

// required lists the permissions of the features that a caller must have, or the session is
// refused.
func (f Features) required() []Name {
	var need []Name
	for _, feature := range []struct {
		used bool
		name Name
	}{
		{f.Voice, SessionVoice},
		{f.Video, SessionVideo},
		{f.Incognito, SessionIncognito},
		{f.Navigate, SessionNavigate},
		{f.Memory, SessionMemory},
		{f.Tools, SessionTools},
		{f.Connectors, SessionConnectors},
	} {
		if feature.used {
			need = append(need, feature.name)
		}
	}
	return need
}

// optional lists the permissions of the features that the session goes without when the caller
// lacks the permission.
func (f Features) optional() []Name {
	var used []Name
	if f.Search {
		used = append(used, SearchRun)
	}
	if f.Scheduling {
		used = append(used, TaskManage)
	}
	return used
}

// Uses lists the permissions of both kinds.
func (f Features) Uses() []Name {
	return slices.Concat(f.required(), f.optional())
}

// SessionResult is what check 2 decided for a session an end user's device opened.
type SessionResult struct {
	// Missing are the permissions the session needs that the caller does not have.
	Missing []Name
	// Dropped lists the permissions whose features the session goes without, sorted.
	Dropped []Name
	// Shadow is true when shadow mode let a session through that enforce would have refused or
	// stripped of features.
	Shadow bool
}

// Drop lists the permissions whose features to remove from the session.
func (r SessionResult) Drop() []Name {
	if r.Shadow {
		return nil
	}
	return r.Dropped
}

// Err refuses the session, or is nil.
func (r SessionResult) Err() error {
	if r.Shadow || r.Missing == nil {
		return nil
	}
	return &DeniedError{Missing: r.Missing}
}

// decideSession decides what a device with set may have of a session with features. inherited
// holds the permissions that the session it carries on already used. They are not checked again.
func decideSession(mode config.PermissionsMode, set Set, features Features, inherited []Name) SessionResult {
	if mode == config.PermissionsOff {
		return SessionResult{}
	}
	var dropped []Name
	for _, name := range features.optional() {
		if !set.Can(name) && !slices.Contains(inherited, name) {
			dropped = append(dropped, name)
		}
	}
	slices.Sort(dropped)
	missing := set.Missing(slices.DeleteFunc(features.required(), func(name Name) bool {
		return slices.Contains(inherited, name)
	}))
	result := SessionResult{Missing: missing, Dropped: dropped}
	if mode != config.PermissionsShadow || (dropped == nil && missing == nil) {
		return result
	}
	result.Shadow = true
	return result
}

// OperationResult is what check 1 decided for an operation an end user's device called.
type OperationResult struct {
	// Listed is true when Operations or Variants has the operation. A device is always refused an operation
	// that is not listed.
	Listed bool
	// Missing are the permissions the operation needs that the caller does not have.
	Missing []Name
	// Refuse is true when enforce mode refuses the operation.
	Refuse bool
	// Shadow says shadow admitted an operation enforce would have refused.
	Shadow bool
}

// decideOperation decides whether a device with set may call operation.
func decideOperation(mode config.PermissionsMode, set Set, operation string) OperationResult {
	if mode == config.PermissionsOff {
		return OperationResult{}
	}
	need, listed := Operations[operation]
	if !listed {
		need, listed = Variants[operation]
	}
	result := OperationResult{Listed: listed}
	if listed {
		result.Missing = set.Missing(need)
		if result.Missing == nil {
			return result
		}
	}
	if mode == config.PermissionsShadow {
		result.Shadow = true
		return result
	}
	result.Refuse = true
	return result
}
