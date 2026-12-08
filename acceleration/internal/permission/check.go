package permission

import (
	"slices"

	"github.com/GetStream/Vision-Agents/acceleration/internal/config"
)

// Features are what a session has that a permission guards.
type Features struct {
	Voice, Video, Incognito, Navigate, Memory, Tools, Connectors bool
	// Search and Scheduling the agent config turns on by itself, so a caller without their
	// permission gets a session without them rather than a refusal. To refuse one instead, move
	// it to required.
	Search, Scheduling bool
}

// required are the permissions of the features a caller without them is refused, each listed by
// hand.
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

// optional are the permissions of the features a caller without them gets the session without.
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

// Uses are the permissions the features need, those refused and those taken out.
func (f Features) Uses() []Name {
	return slices.Concat(f.required(), f.optional())
}

// SessionResult is what check 2 decided for a session an end user's device opened.
type SessionResult struct {
	// Missing are the permissions the session needs that the caller does not have.
	Missing []Name
	// Dropped are the features, by permission, the session goes without, sorted.
	Dropped []Name
	// Shadow says shadow admitted, whole, a session enforce would have refused or taken
	// features out of.
	Shadow bool
}

// Drop are the features, by permission, to take out of the session.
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

// CheckSession decides what a device with set may have of a session with features. inherited are
// the permissions the session it carries on already used, which are not asked for again. In
// shadow it counts each feature enforce would refuse or take out in WouldRefuse.
func CheckSession(mode config.PermissionsMode, set Set, features Features, inherited []Name) SessionResult {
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
	for _, name := range slices.Concat(dropped, missing) {
		WouldRefuse.WithLabelValues("session", string(set.Line()), string(name)).Inc()
	}
	return result
}

// OperationResult is what check 1 decided for an operation an end user's device called.
type OperationResult struct {
	// Listed says Operations names the operation. One it does not is refused to every device.
	Listed bool
	// Missing are the permissions the operation needs that the caller does not have.
	Missing []Name
	// Refuse says enforce refuses the operation.
	Refuse bool
	// Shadow says shadow admitted an operation enforce would have refused.
	Shadow bool
}

// CheckOperation decides whether a device with set may call operation. In shadow it counts an
// operation enforce would refuse in WouldRefuse.
func CheckOperation(mode config.PermissionsMode, set Set, operation string) OperationResult {
	if mode == config.PermissionsOff {
		return OperationResult{}
	}
	need, listed := Operations[operation]
	result := OperationResult{Listed: listed}
	if listed {
		result.Missing = set.Missing(need)
		if result.Missing == nil {
			return result
		}
	}
	if mode == config.PermissionsShadow {
		WouldRefuse.WithLabelValues("operation", string(set.Line()), operation).Inc()
		result.Shadow = true
		return result
	}
	result.Refuse = true
	return result
}
