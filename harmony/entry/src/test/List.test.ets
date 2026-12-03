import modelsTest from './ets/test/Models.test';
import syncTest from './ets/test/Sync.test';
import hostRouteResolverTest from './ets/test/HostRouteResolver.test';
import hostKeyStoreTest from './ets/test/HostKeyStore.test';

export default function testsuite() {
  modelsTest();
  syncTest();
  hostRouteResolverTest();
  hostKeyStoreTest();
}
