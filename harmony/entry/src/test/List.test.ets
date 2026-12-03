import modelsTest from './ets/test/Models.test';
import syncTest from './ets/test/Sync.test';

export default function testsuite() {
  modelsTest();
  syncTest();
}
