const assert = require('assert');
const fs = require('fs');
const path = require('path');
const ts = require('typescript');

const sourcePath = path.join(__dirname, '..', 'playbackOrder.ts');
assert(fs.existsSync(sourcePath), 'playbackOrder.ts ainda não foi criado');
const source = fs.readFileSync(sourcePath, 'utf8');
const compiled = ts.transpileModule(source, {
  compilerOptions: {
    module: ts.ModuleKind.CommonJS,
    target: ts.ScriptTarget.ES2020,
  },
  fileName: sourcePath,
}).outputText;
const moduleUnderTest = { exports: {} };
new Function('exports', 'require', 'module', '__filename', '__dirname', compiled)(
  moduleUnderTest.exports,
  require,
  moduleUnderTest,
  sourcePath,
  path.dirname(sourcePath)
);

const { buildShuffledQueue } = moduleUnderTest.exports;
assert.strictEqual(typeof buildShuffledQueue, 'function', 'buildShuffledQueue não foi implementada');

const tracks = [{ id: 'A' }, { id: 'B' }, { id: 'C' }, { id: 'D' }];
const shuffled = buildShuffledQueue(tracks, 'C', () => 0);
assert.strictEqual(shuffled[0].id, 'C', 'Ativar aleatoriedade deve preservar a música atual');
assert.deepStrictEqual(
  [...new Set(shuffled.map((track) => track.id))].sort(),
  ['A', 'B', 'C', 'D'],
  'Cada música deve aparecer exatamente uma vez antes da próxima rodada'
);

console.log('Ordem aleatória preserva a faixa atual e não repete músicas.');
