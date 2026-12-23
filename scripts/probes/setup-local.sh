#!/usr/bin/env bash
# Ubuntu-only Phase 0 tools. No sudo, system services, cloud changes or global installs.
set -euo pipefail
if [[ "${1:-}" != --run ]]; then
  echo 'Usage: bash scripts/probes/setup-local.sh --run (downloads local test tools)'
  exit 2
fi
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
mkdir -p .local/tools/espeak .local/probes
archive=.local/tools/vikunja-v2.9.1.zip
if [[ ! -f "$archive" ]]; then
  curl -fL --retry 2 'https://github.com/go-vikunja/vikunja/releases/download/v2.9.1/vikunja-v2.9.1-linux-amd64-full.zip' -o "$archive"
fi
# Digest published on the official GitHub release asset.
printf '%s  %s\n' '9c937b7dc63fcf2edecd1ca5ef95cfa70655580e98228205e16c17f9f4019186' "$archive" | sha256sum --check
python3 - <<'PY'
from pathlib import Path
from zipfile import ZipFile
with ZipFile('.local/tools/vikunja-v2.9.1.zip') as archive:
    target = Path('.local/tools/vikunja')
    target.write_bytes(archive.read('vikunja-v2.9.1-linux-amd64'))
    target.chmod(0o700)
PY
PLAYWRIGHT_BROWSERS_PATH="$PWD/.local/browsers" node node_modules/playwright/cli.js install chromium --only-shell
if [[ ! -x .local/tools/espeak/root/usr/bin/espeak-ng ]]; then
  (
    cd .local/tools/espeak
    apt download espeak-ng espeak-ng-data libespeak-ng1 libpcaudio0 libsonic0
    for package in *.deb; do dpkg-deb -x "$package" root; done
  )
fi
export LD_LIBRARY_PATH="$PWD/.local/tools/espeak/root/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export ESPEAK_DATA_PATH="$PWD/.local/tools/espeak/root/usr/lib/x86_64-linux-gnu/espeak-ng-data"
.local/tools/espeak/root/usr/bin/espeak-ng -w .local/probes/voice-question.wav 'Thea, what is the status of my jobs?'
.local/tools/espeak/root/usr/bin/espeak-ng -w .local/probes/voice-interrupt.wav 'Actually, tell me what is happening with my jobs now?'
ffmpeg -y -loglevel error -i .local/probes/voice-question.wav -af 'adelay=6000,apad=pad_dur=6' -ar 48000 -ac 1 -c:a pcm_s16le .local/probes/voice-input.wav
.local/tools/espeak/root/usr/bin/espeak-ng -w .local/probes/phase2-question.wav 'What changed in this repository today?'
.local/tools/espeak/root/usr/bin/espeak-ng -w .local/probes/phase2-correction.wav 'Actually, I meant yesterday.'
.local/tools/espeak/root/usr/bin/espeak-ng -w .local/probes/phase2-approval.wav 'Delete the README file.'
ffmpeg -y -loglevel error -i .local/probes/phase2-question.wav -af 'adelay=6000,apad=pad_dur=30' -ar 48000 -ac 1 -c:a pcm_s16le .local/probes/phase2-input.wav
echo 'Local tools ready. The WAV contains synthetic test speech, not a microphone recording.'
