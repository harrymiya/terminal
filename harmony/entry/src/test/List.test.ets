import modelsTest from './ets/test/Models.test';
import syncTest from './ets/test/Sync.test';
import hostRouteResolverTest from './ets/test/HostRouteResolver.test';
import hostKeyStoreTest from './ets/test/HostKeyStore.test';
import terminalTest from './ets/test/Terminal.test';
import terminalScrollTest from './ets/test/TerminalScroll.test';
import sessionPolicyTest from './ets/test/SessionPolicy.test';
import sessionCoordinatorTest from './ets/test/SessionCoordinator.test';
import managementPolicyTest from './ets/test/ManagementPolicy.test';
import remoteFilePolicyTest from './ets/test/RemoteFilePolicy.test';
import managementQueueTest from './ets/test/ManagementMutationQueue.test';
import autoConfirmPolicyTest from './ets/test/AutoConfirmPolicy.test';
import quotaPolicyTest from './ets/test/QuotaPolicy.test';
import operationLogPolicyTest from './ets/test/OperationLogPolicy.test';
import updatePolicyTest from './ets/test/UpdatePolicy.test';

export default function testsuite() {
  modelsTest();
  syncTest();
  hostRouteResolverTest();
  hostKeyStoreTest();
  terminalTest();
  terminalScrollTest();
  sessionPolicyTest();
  sessionCoordinatorTest();
  managementPolicyTest();
  remoteFilePolicyTest();
  managementQueueTest();
  autoConfirmPolicyTest();
  quotaPolicyTest();
  operationLogPolicyTest();
  updatePolicyTest();
}
