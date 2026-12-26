import charWidthTest from './CharWidth.test';
import clusterTest from './Cluster.test';
import protocolTest from './CmuxProtocol.test';
import gridModelTest from './GridModel.test';
import pairingLinkTest from './PairingLink.test';
import pollerTest from './Poller.test';

export default function testsList() {
  charWidthTest();
  clusterTest();
  gridModelTest();
  protocolTest();
  pairingLinkTest();
  pollerTest();
}
