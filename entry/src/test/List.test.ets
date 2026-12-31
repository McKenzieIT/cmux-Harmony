import charWidthTest from './CharWidth.test';
import clusterTest from './Cluster.test';
import protocolTest from './CmuxProtocol.test';
import gridModelTest from './GridModel.test';
import keyBarTest from './KeyBar.test';
import pairingLinkTest from './PairingLink.test';
import pollerTest from './Poller.test';
import scrollbackModelTest from './ScrollbackModel.test';
import sharedSizingTest from './SharedSizing.test';
import workspaceSectionsTest from './WorkspaceSections.test';

export default function testsList() {
  charWidthTest();
  clusterTest();
  gridModelTest();
  keyBarTest();
  protocolTest();
  pairingLinkTest();
  pollerTest();
  scrollbackModelTest();
  sharedSizingTest();
  workspaceSectionsTest();
}
