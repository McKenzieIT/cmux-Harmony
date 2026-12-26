package cli

import (
	"fmt"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/service"
)

func (e *env) serviceCmd(args []string) error {
	if len(args) == 0 {
		return fmt.Errorf("%w: %v", errUsage, errNoServiceArg)
	}
	switch args[0] {
	case "install":
		path, err := service.Install(logPath())
		if err != nil {
			return err
		}
		fmt.Fprintf(e.stdout, "Installed %s\n", path)
		fmt.Fprintf(e.stdout, "Logs     %s\n", logPath())
		fmt.Fprintln(e.stdout, "The gateway now starts at login and is restarted whenever it exits.")
	case "uninstall":
		if err := service.Uninstall(); err != nil {
			return err
		}
		fmt.Fprintln(e.stdout, "LaunchAgent removed")
	case "restart":
		if err := service.Restart(); err != nil {
			return err
		}
		fmt.Fprintln(e.stdout, "LaunchAgent restarted")
	case "status":
		st, err := service.Status()
		if err != nil {
			return err
		}
		switch {
		case !st.Installed:
			fmt.Fprintln(e.stdout, "LaunchAgent is not installed")
		case st.Loaded:
			fmt.Fprintf(e.stdout, "LaunchAgent is running (%s)\n", st.PlistPath)
		default:
			fmt.Fprintf(e.stdout, "LaunchAgent is installed but not loaded (%s)\n", st.PlistPath)
			if st.Detail != "" {
				fmt.Fprintln(e.stdout, st.Detail)
			}
		}
	default:
		return fmt.Errorf("%w: %v", errUsage, errNoServiceArg)
	}
	return nil
}
