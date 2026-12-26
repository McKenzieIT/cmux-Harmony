//go:build !darwin

package service

// PlistPath is unavailable without launchd.
func PlistPath() (string, error) { return "", ErrUnsupported }

// Install is unavailable without launchd.
func Install(string) (string, error) { return "", ErrUnsupported }

// Uninstall is unavailable without launchd.
func Uninstall() error { return ErrUnsupported }

// Restart is unavailable without launchd.
func Restart() error { return ErrUnsupported }

// Status is unavailable without launchd.
func Status() (Info, error) { return Info{}, ErrUnsupported }
