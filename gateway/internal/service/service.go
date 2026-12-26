// Package service manages the launchd LaunchAgent that keeps the gateway
// running in the background on macOS.
package service

import "errors"

// Label is the launchd label of the gateway's LaunchAgent.
const Label = "com.mckenzie.cmuxharmony.gateway"

// ErrUnsupported is returned on platforms without launchd.
var ErrUnsupported = errors.New("background service management is only available on macOS")

// Info describes the LaunchAgent.
type Info struct {
	Installed bool   `json:"installed"`
	Loaded    bool   `json:"loaded"`
	PlistPath string `json:"plist_path,omitempty"`
	Detail    string `json:"detail,omitempty"`
}
