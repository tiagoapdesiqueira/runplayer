const assert = require('assert');
const fs = require('fs');
const path = require('path');

const root = path.join(__dirname, '..');
const engine = fs.readFileSync(
  path.join(root, 'modules', 'runplayer-audio', 'ios', 'AudioEnginePlayer.swift'),
  'utf8'
);
const moduleSource = fs.readFileSync(
  path.join(root, 'modules', 'runplayer-audio', 'ios', 'RunplayerAudioModule.swift'),
  'utf8'
);

assert(
  /resumeAfterInterruption/.test(engine),
  'O player precisa lembrar se tocava antes de uma interrupção'
);
assert(
  /func play\(\)[\s\S]*?setActive\(true\)/.test(engine),
  'play() precisa reativar a sessão de áudio antes de retomar'
);
assert(
  /togglePlayPauseCommand\.addTarget/.test(engine),
  'O comando de alternância dos EarPods precisa ser tratado'
);
assert(
  /setRepeatMode/.test(engine) && /AsyncFunction\("setRepeatMode"\)/.test(moduleSource),
  'Os modos de repetição precisam chegar ao motor nativo'
);
for (const mode of ['case .off:', 'case .track:', 'case .queue:']) {
  assert(engine.includes(mode), `O término da faixa não trata ${mode}`);
}
assert(
  /removeTarget/.test(engine),
  'Os handlers remotos precisam ser removidos ao destruir o player'
);

console.log('Contrato nativo de interrupções, EarPods e repetição validado.');
