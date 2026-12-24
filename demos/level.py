"""python3 level.py VIDEO SUBTITLES OUT: makes every spoken line equally loud. The picture is copied untouched."""
import array, re, subprocess, sys, tempfile, wave
video, subtitles, out = sys.argv[1:4]; target = -17.0; folder = tempfile.mkdtemp(); ffmpeg = ['ffmpeg', '-nostdin', '-y', '-v']
subprocess.run([*ffmpeg, 'error', '-i', video, '-vn', '-sn', '-ar', '48000', '-c:a', 'pcm_s16le', folder + '/in.wav'], check=True)
with wave.open(folder + '/in.wav') as f: params = f.getparams(); samples = array.array('h', f.readframes(f.getnframes()))
seconds = lambda t: sum(float(x) * y for x, y in zip(t.replace(',', '.').split(':'), (3600, 60, 1)))
cues = [(seconds(a), seconds(b)) for a, b in re.findall(r'([\d:,]+) --> ([\d:,]+)', open(subtitles).read())]
rate, channels, floats = params.framerate, params.nchannels, array.array('f', samples)
for index, (start, end) in enumerate(cues):
    heard = subprocess.run([*ffmpeg, 'info', '-ss', str(start), '-t', str(end - start), '-i', folder + '/in.wav', '-af', 'ebur128=framelog=quiet', '-f', 'null', '-'], capture_output=True, text=True).stderr
    gain = 10 ** (max(-9, min(9, target - float(re.findall(r' I:\s+(-?[\d.]+) LUFS', heard)[-1]))) / 20)
    # Change over in the silence between lines, never inside a word.
    first = 0 if index == 0 else (cues[index - 1][1] + start) / 2; last = params.nframes / rate if index == len(cues) - 1 else (end + cues[index + 1][0]) / 2
    for i in range(int(first * rate) * channels, min(len(samples), int(last * rate) * channels)): floats[i] = samples[i] * gain / 32768
with open(folder + '/even.f32', 'wb') as f: floats.tofile(f)
subprocess.run([*ffmpeg, 'error', '-f', 'f32le', '-ar', str(rate), '-ac', str(channels), '-i', folder + '/even.f32', '-af', 'alimiter=limit=0.84:level=false', '-c:a', 'aac', '-b:a', '192k', folder + '/even.m4a'], check=True)
subprocess.run([*ffmpeg, 'error', '-i', video, '-i', folder + '/even.m4a', '-map', '0:v', '-map', '1:a', '-map', '0:s?', '-c', 'copy', '-movflags', '+faststart', out], check=True)
