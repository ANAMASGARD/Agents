package main

import (
	"log/slog"

	"github.com/GetStream/Vision-Agents/acceleration/internal/config"
)

// warnPermissions says at startup when end-user devices are refused nothing, or only logged.
func warnPermissions(settings config.Config, logger *slog.Logger) {
	switch settings.Permissions.Mode {
	case config.PermissionsOff:
		logger.Warn("permissions are off: end-user devices are refused nothing", "set", "ROUTER_PERMISSIONS_MODE")
	case config.PermissionsShadow:
		logger.Warn("permissions are in shadow: refusals are logged as would refuse and "+
			"the request is admitted", "set", "ROUTER_PERMISSIONS_MODE")
	}
}
