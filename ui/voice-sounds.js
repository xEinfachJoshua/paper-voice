// Paper Voice · radio tones, synthesised with WebAudio (no sound files).
// Listens for { action: 'voiceSound', data: { name, volume } } from the client engine. Self-contained: the same
// file runs in rp-core's UI and in the standalone resource "paper_voice" (tools/voice-standalone.sh copies it).
//
//   permit   talk permit after pressing push-to-talk (speak after it)
//   txOff    own transmission ended
//   rxOn     somebody starts transmitting (squelch opens)
//   rxOff    transmission over (squelch tail)
//   busy     channel busy, or transmitting not allowed
//   timeout  transmit time is up
//   join     frequency joined          leave   radio off
//   static   quiet noise while somebody transmits: data.on = true / false
(() => {
  'use strict';

  let ctx = null;
  let noise = null;
  let bed = null;

  function audio() {
    ctx = ctx || new (window.AudioContext || window.webkitAudioContext)();
    if (ctx.state === 'suspended') ctx.resume();
    return ctx;
  }

  function noiseBuffer() {
    if (noise) return noise;
    const a = audio();
    noise = a.createBuffer(1, a.sampleRate, a.sampleRate);
    const samples = noise.getChannelData(0);
    for (let i = 0; i < samples.length; i += 1) samples[i] = Math.random() * 2 - 1;
    return noise;
  }

  function tone(freq, at, length, volume, wave = 'sine') {
    const a = audio();
    const start = a.currentTime + at;
    const osc = a.createOscillator();
    const gain = a.createGain();
    osc.type = wave;
    osc.frequency.value = freq;
    gain.gain.setValueAtTime(0.0001, start);
    gain.gain.exponentialRampToValueAtTime(Math.max(0.0002, volume), start + 0.008);
    gain.gain.setValueAtTime(Math.max(0.0002, volume), start + Math.max(0.01, length - 0.02));
    gain.gain.exponentialRampToValueAtTime(0.0001, start + length);
    osc.connect(gain).connect(a.destination);
    osc.start(start);
    osc.stop(start + length + 0.02);
  }

  // noise burst through a band-pass: sounds like a squelch opening or closing
  function burst(at, length, volume, center = 1900) {
    const a = audio();
    const start = a.currentTime + at;
    const src = a.createBufferSource();
    const band = a.createBiquadFilter();
    const gain = a.createGain();
    src.buffer = noiseBuffer();
    band.type = 'bandpass';
    band.frequency.value = center;
    band.Q.value = 0.9;
    gain.gain.setValueAtTime(Math.max(0.0002, volume), start);
    gain.gain.exponentialRampToValueAtTime(0.0001, start + length);
    src.connect(band).connect(gain).connect(a.destination);
    src.start(start);
    src.stop(start + length + 0.02);
  }

  const SOUNDS = {
    permit: (v) => { tone(1568, 0, 0.05, v * 0.16); tone(2093, 0.07, 0.07, v * 0.16); },
    txOff: (v) => { burst(0, 0.06, v * 0.22, 2400); },
    rxOn: (v) => { burst(0, 0.08, v * 0.3); tone(1200, 0.0, 0.03, v * 0.05); },
    rxOff: (v) => { burst(0, 0.2, v * 0.28, 1600); },
    busy: (v) => { for (let i = 0; i < 3; i += 1) tone(480, i * 0.17, 0.11, v * 0.12, 'square'); },
    timeout: (v) => { tone(880, 0, 0.12, v * 0.14); tone(660, 0.15, 0.12, v * 0.14); tone(440, 0.3, 0.22, v * 0.14); },
    join: (v) => { tone(1320, 0, 0.06, v * 0.1); },
    leave: (v) => { tone(660, 0, 0.09, v * 0.1); },
  };

  function staticBed(on, volume) {
    if (bed) {
      const old = bed;
      bed = null;
      try {
        old.gain.gain.setTargetAtTime(0.0001, audio().currentTime, 0.03);
        old.src.stop(audio().currentTime + 0.2);
      } catch (e) { /* already stopped */ }
    }
    if (!on) return;
    const a = audio();
    const src = a.createBufferSource();
    const high = a.createBiquadFilter();
    const band = a.createBiquadFilter();
    const gain = a.createGain();
    src.buffer = noiseBuffer();
    src.loop = true;
    high.type = 'highpass';
    high.frequency.value = 600;
    band.type = 'bandpass';
    band.frequency.value = 2300;
    band.Q.value = 0.6;
    gain.gain.value = Math.max(0.0002, volume * 0.035);
    src.connect(high).connect(band).connect(gain).connect(a.destination);
    src.start();
    bed = { src, gain };
    // safety net: if the end never arrives (connection lost) the noise stops by itself
    setTimeout(() => { if (bed && bed.src === src) staticBed(false, 0); }, 90000);
  }

  window.addEventListener('message', (event) => {
    const message = event.data;
    if (!message || message.action !== 'voiceSound' || !message.data) return;
    const { name, on } = message.data;
    const volume = Math.max(0, Math.min(1, Number(message.data.volume) || 0));
    try {
      if (name === 'static') staticBed(!!on && volume > 0, volume);
      else if (SOUNDS[name] && volume > 0) SOUNDS[name](volume);
    } catch (e) { /* no sound is not an error */ }
  });

  // preview in a browser: ?funkton=permit, then click
  const preview = new URLSearchParams(location.search).get('funkton');
  if (preview) window.addEventListener('click', () => window.postMessage({ action: 'voiceSound', data: { name: preview, on: true, volume: 0.6 } }, '*'), { once: true });
})();
