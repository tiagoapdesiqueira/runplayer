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

const appSource = fs.readFileSync(path.join(__dirname, '..', 'App.tsx'), 'utf8');
const shuffleHandler = appSource.match(
  /const shuffle = async \(\) => \{([\s\S]*?)\r?\n  \};\r?\n\r?\n  const cycleRepeat/
);
assert(shuffleHandler, 'Não foi possível localizar o handler da aleatoriedade');
assert(
  shuffleHandler[1].includes('AudioPlayer.replaceQueueKeepingCurrent'),
  'A aleatoriedade deve reordenar a fila sem recarregar a faixa atual'
);
for (const forbidden of ['buildQueue(', 'seekTo(', 'AudioPlayer.play(', 'AudioPlayer.pause(']) {
  assert(
    !shuffleHandler[1].includes(forbidden),
    `O clique na aleatoriedade não pode acionar o transporte: ${forbidden}`
  );
}

const nativeSource = fs.readFileSync(
  path.join(
    __dirname,
    '..',
    'modules',
    'runplayer-audio',
    'ios',
    'AudioEnginePlayer.swift'
  ),
  'utf8'
);
const nativeReplacement = nativeSource.match(
  /func replaceQueueKeepingCurrent[\s\S]*?\r?\n    private func applyPendingQueueReplacement/
);
assert(nativeReplacement, 'O motor nativo não implementa a troca de ordem preservando a faixa');
for (const forbidden of ['loadTrack(', 'stopNode(', 'currentNode.play(', 'currentNode.pause(', 'seek(to:']) {
  assert(
    !nativeReplacement[0].includes(forbidden),
    `Reordenar a fila não pode alterar o nó de áudio atual: ${forbidden}`
  );
}

console.log('Ordem aleatória preserva a faixa atual e não repete músicas.');
