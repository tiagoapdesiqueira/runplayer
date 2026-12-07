const assert = require('assert');
const fs = require('fs');
const path = require('path');
const ts = require('typescript');

const root = path.join(__dirname, '..');
const sourcePath = path.join(root, 'audioTrim.ts');
const compiled = ts.transpileModule(fs.readFileSync(sourcePath, 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  fileName: sourcePath,
}).outputText;
const moduleUnderTest = { exports: {} };
new Function('exports', 'require', 'module', compiled)(
  moduleUnderTest.exports,
  require,
  moduleUnderTest
);

const { normalizeTrimRange, migrateTrimReferences, positionAfterTrim } =
  moduleUnderTest.exports;

assert.deepStrictEqual(normalizeTrimRange(12, 200, 180), {
  start: 12,
  end: 180,
  duration: 168,
});
assert.strictEqual(normalizeTrimRange(9.9, 10, 10).duration, 0.5);

const migrated = migrateTrimReferences({
  playlists: [{ id: 'p', trackIds: ['antes.mp3', 'outra.mp3'] }],
  recentlyPlayed: ['antes.mp3', 'outra.mp3'],
  metadataCache: {
    'antes.mp3': { title: 'Música', artist: 'Artista', artworkUri: 'file:///capa.jpg' },
  },
  resume: { trackId: 'antes.mp3', position: 42 },
  oldId: 'antes.mp3',
  newId: 'antes.m4a',
  trimStart: 12,
  newDuration: 120,
});
assert.deepStrictEqual(migrated.playlists[0].trackIds, ['antes.m4a', 'outra.mp3']);
assert.deepStrictEqual(migrated.recentlyPlayed, ['antes.m4a', 'outra.mp3']);
assert.strictEqual(migrated.metadataCache['antes.mp3'], undefined);
assert.deepStrictEqual(migrated.metadataCache['antes.m4a'], {
  title: 'Música',
  artist: 'Artista',
  artworkUri: 'file:///capa.jpg',
  durationSec: 120,
});
assert.deepStrictEqual(migrated.resume, { trackId: 'antes.m4a', position: 30 });
assert.strictEqual(positionAfterTrim(42, 12, 120), 30);
assert.strictEqual(positionAfterTrim(5, 12, 120), 0);

const nativePath = path.join(
  root,
  'modules',
  'runplayer-audio-editor',
  'ios',
  'RunplayerAudioEditorModule.swift'
);
assert(fs.existsSync(nativePath), 'O módulo nativo de recorte ainda não existe');
const native = fs.readFileSync(nativePath, 'utf8');
for (const contract of [
  'AVAudioFile(forReading:',
  'AsyncFunction("analyze")',
  'AsyncFunction("trim")',
  'AsyncFunction("startPreview")',
  'exporter.timeRange',
  'validateTrimmedAudio',
]) {
  assert(native.includes(contract), `Contrato nativo ausente: ${contract}`);
}

const app = fs.readFileSync(path.join(root, 'App.tsx'), 'utf8');
assert(app.includes("text: 'Recortar áudio'"), 'O menu da música precisa abrir o recorte');
assert(app.includes('<AudioTrimEditor'), 'O editor de recorte precisa estar ligado ao aplicativo');
assert(
  app.includes('migrateTrimReferences') && app.includes('positionAfterTrim'),
  'O salvamento precisa migrar as referências e restaurar a posição'
);

const editor = fs.readFileSync(path.join(root, 'AudioTrimEditor.tsx'), 'utf8');
assert(
  editor.includes('onPanResponderRelease'),
  'Soltar os marcadores precisa iniciar a prévia do ponto ajustado'
);
assert(
  /endRef\.current\s*-\s*10/.test(editor),
  'A prévia do fim precisa começar dez segundos antes do marcador'
);

console.log('Recorte, migração de referências e contrato nativo validados.');
