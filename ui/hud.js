// Paper Voice · built-in indicator and hints. Messages come from the client engine:
//   { action: 'voice', data: { on, muted, blocked, talking, radio, rx, channel, level, levels, label, call, speaker, range } }
//   { action: 'notify', data: { message, kind } }
(() => {
  'use strict';

  const box = document.getElementById('voice');
  const label = document.getElementById('voice-label');
  const radio = document.getElementById('voice-radio');
  const toasts = document.getElementById('toasts');
  let wanted = true;
  let last = null;

  function show(d) {
    last = d;
    if (!wanted || !d || !d.on) { box.classList.add('hidden'); return; }
    box.classList.remove('hidden');
    const levels = Math.max(1, Number(d.levels) || 3);
    const lit = Math.max(1, Math.round((Number(d.level) || 1) / levels * 3));
    [...box.querySelectorAll('.bars i')].forEach((bar, i) => bar.classList.toggle('on', !d.muted && i < lit));
    box.classList.toggle('talking', !!d.talking);
    box.classList.toggle('muted', !!d.muted);
    box.classList.toggle('tx', !!d.radio);
    box.classList.toggle('rx', !!d.rx && !d.radio);
    label.textContent = d.blocked ? d.blocked : (d.label || '');
    radio.classList.toggle('hidden', !(Number(d.channel) > 0));
    radio.textContent = Number(d.channel) > 0 ? `${d.channel}` : '';
  }

  function toast(message, kind) {
    if (!message) return;
    const node = document.createElement('div');
    node.className = `toast ${kind === 'error' ? 'error' : ''}`;
    node.textContent = String(message);
    toasts.appendChild(node);
    while (toasts.children.length > 3) toasts.firstChild.remove();
    setTimeout(() => node.remove(), 4200);
  }

  window.addEventListener('message', (event) => {
    const message = event.data || {};
    if (message.action === 'voice') show(message.data);
    else if (message.action === 'notify' && message.data) toast(message.data.message, message.data.kind);
  });

  // Ask the client script whether the indicator is wanted (config.lua: hud) and for the current state.
  const resource = typeof GetParentResourceName === 'function' ? GetParentResourceName() : null;
  if (resource) {
    fetch(`https://${resource}/hudReady`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' })
      .then((r) => r.json())
      .then((answer) => { wanted = !answer || answer.show !== false; show(last); })
      .catch(() => {});
  } else {
    // opened in a browser: show a sample
    show({ on: true, level: 2, levels: 3, label: 'Normal', channel: 12, rx: true, talking: true });
    toast('Channel busy. Wait until it is free.', 'error');
  }
})();
