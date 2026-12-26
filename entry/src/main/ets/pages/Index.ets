import { AppRuntime } from '../common/AppRuntime';
import { AppStore } from '../store/AppStore';
import { FeedView } from '../view/FeedView';
import { HomeView } from '../view/HomeView';
import { PairingView } from '../view/PairingView';
import { TerminalView } from '../view/TerminalView';

/**
 * Root page: a Navigation whose content is the pairing screen until a Mac is
 * paired, then the workspace list. Terminal and approvals pages are pushed as
 * NavDestinations.
 */
@Entry
@ComponentV2
struct Index {
  private pathStack: NavPathStack = new NavPathStack();
  private store: AppStore = AppStore.instance;

  aboutToAppear(): void {
    this.store.toastSink = (message: string): void => {
      this.getUIContext().getPromptAction().showToast({ message: message });
    };
    AppRuntime.bootstrap();
  }

  onBackPress(): boolean {
    // Navigation normally pops its own destinations; this is the fallback.
    if (this.pathStack.size() > 0) {
      this.pathStack.pop();
      return true;
    }
    return false;
  }

  @Builder
  destinationBuilder(name: string) {
    if (name === 'terminal') {
      TerminalView()
    } else if (name === 'feed') {
      FeedView()
    }
  }

  build() {
    Navigation(this.pathStack) {
      if (this.store.pairing === null) {
        PairingView()
      } else {
        HomeView({ stack: this.pathStack })
      }
    }
    .hideTitleBar(true)
    .hideToolBar(true)
    .mode(NavigationMode.Stack)
    .navDestination(this.destinationBuilder)
  }
}
