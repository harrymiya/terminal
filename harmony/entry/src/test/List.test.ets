import modelsTest from './ets/test/Models.test';
import syncTest from './ets/test/Sync.test';
import hostRouteResolverTest from './ets/test/HostRouteResolver.test';
import hostKeyStoreTest from './ets/test/HostKeyStore.test';
import terminalTest from './ets/test/Terminal.test';
import terminalScrollTest from './ets/test/TerminalScroll.test';
import sessionPolicyTest from './ets/test/SessionPolicy.test';
import sessionCoordinatorTest from './ets/test/SessionCoordinator.test';

export default function testsuite() {
  modelsTest();
  syncTest();
  hostRouteResolverTest();
  hostKeyStoreTest();
  terminalTest();
  terminalScrollTest();
  sessionPolicyTest();
  sessionCoordinatorTest();
}
