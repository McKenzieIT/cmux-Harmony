// Package config stores the gateway's persistent settings.
package config

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

const (
	// DefaultListen is the LAN address the gateway binds.
	DefaultListen = "0.0.0.0:9477"
	// EnvConfigDir overrides the configuration directory (mainly for tests).
	EnvConfigDir = "CMUX_HARMONY_CONFIG_DIR"
)

// Config is the on-disk gateway.json.
type Config struct {
	// Listen is the host:port the WebSocket server binds.
	Listen string `json:"listen,omitempty"`
	// SocketPath is an explicit cmux control-socket location; empty means auto-discover.
	SocketPath string `json:"socket_path,omitempty"`
	// AdvertiseHost is the address phones are told to connect to; empty means pick a LAN IP.
	AdvertiseHost string `json:"advertise_host,omitempty"`
	// Name is the Mac name shown on the phone.
	Name string `json:"name,omitempty"`
	// Token is the pairing bearer token.
	Token string `json:"token"`
}

// Dir returns the configuration directory.
func Dir() (string, error) {
	if d := os.Getenv(EnvConfigDir); d != "" {
		return d, nil
	}
	base, err := os.UserConfigDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(base, "cmux-harmony"), nil
}

// Path returns the configuration file path.
func Path() (string, error) {
	d, err := Dir()
	if err != nil {
		return "", err
	}
	return filepath.Join(d, "gateway.json"), nil
}

// Default returns the built-in defaults.
func Default() *Config {
	return &Config{Listen: DefaultListen}
}

// Load reads the config file, returning defaults when it does not exist yet.
func Load() (*Config, error) {
	c := Default()
	p, err := Path()
	if err != nil {
		return nil, err
	}
	b, err := os.ReadFile(p)
	if errors.Is(err, os.ErrNotExist) {
		return c, nil
	}
	if err != nil {
		return nil, err
	}
	if err := json.Unmarshal(b, c); err != nil {
		return nil, fmt.Errorf("parsing %s: %w", p, err)
	}
	if c.Listen == "" {
		c.Listen = DefaultListen
	}
	return c, nil
}

// Save writes the config with owner-only permissions.
func (c *Config) Save() error {
	if c.Listen == "" {
		c.Listen = DefaultListen
	}
	d, err := Dir()
	if err != nil {
		return err
	}
	if err := os.MkdirAll(d, 0o700); err != nil {
		return err
	}
	p, err := Path()
	if err != nil {
		return err
	}
	b, err := json.MarshalIndent(c, "", "  ")
	if err != nil {
		return err
	}
	if err := os.WriteFile(p, append(b, '\n'), 0o600); err != nil {
		return err
	}
	// WriteFile keeps the mode of an existing file; re-apply in case it was loose.
	_ = os.Chmod(p, 0o600)
	return nil
}

// EnsureToken returns the pairing token, generating and persisting one when missing.
func (c *Config) EnsureToken() (string, error) {
	if c.Token != "" {
		return c.Token, nil
	}
	c.Token = NewToken()
	return c.Token, c.Save()
}

// NewToken returns a fresh 256-bit token in URL-safe base64.
func NewToken() string {
	var b [32]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(fmt.Sprintf("config: cannot generate token: %v", err))
	}
	return base64.RawURLEncoding.EncodeToString(b[:])
}
