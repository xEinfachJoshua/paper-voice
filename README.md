# Paper Voice

Proximity, radio and phone voice for **FiveM for GTAV Enhanced**, built on the server-side voice channel API.

The server owns every channel. A client can ask for a speaking range or press push-to-talk, but it cannot join a
radio frequency or a phone call on its own, and it cannot listen in. No Mumble natives, no `sv_mumble`.

Paper Voice comes from Paper RP, a German roleplay server, where the same engine runs inside the server core. This repository is that engine as a resource of its own, without any framework.

> **Status: early release.** The rules are covered by tests that run the engine against a simulated server
> (`tests/`), but the resource has not been battle-tested on live servers yet. Please report what you find.

## What it does

**Speaking**
- Three ranges per speaker: whisper (2 m), normal (8 m), shout (20 m). The range belongs to the speaker, as in
  real life: a whisper carries 2 m no matter how the listener has set their own range.
- A ring on the ground shows the new range for a moment.
- Lips move while a player speaks.

**Surroundings**
- **Closed vehicle:** windows up and doors shut keep your voice inside (3 m at most). Roll a window down or open
  a door and you are heard normally. Bikes, open convertibles and boats count as open.
- **Vehicle loudspeaker:** in the front seats of an emergency vehicle the range key has a fourth step (50 m).
- **Under water** nobody is heard, not on the radio or the phone either.
- **Downed players** can only whisper and cannot use the radio (configurable).
- **Instances:** players in different routing buckets never hear each other. This is automatic.

**Radio**
- Push-to-talk with a **talk permit**, like a digital trunked radio: press, wait for the permit tone, speak.
- **One speaker per frequency.** A second push-to-talk gets the busy tone.
- Transmit time limit (45 s), then the transmission ends by itself.
- Squelch sounds and quiet static while somebody transmits. All tones are synthesised, there are no sound files.
- Hand goes to the shoulder microphone while transmitting. No radio with tied hands.
- What you say into the radio or the phone is also heard by people standing next to you.

**Phone**
- Calls are private channels.
- **Speaker:** with the phone speaker on, everybody within 3 m listens in, without being able to talk into the call.

## Requirements

- A FiveM for GTAV Enhanced server whose build has the voice channel API (`CreateVoiceChannel` and friends).
  With `SetPlayerVoiceProximityRange` (newer builds) one proximity channel per instance is used; without it the
  resource falls back to one channel per range.
- OneSync.
- No other voice resource running (pma-voice, saltychat, the voice part of vMenu ...).

## Install

1. Put the folder into your resources as `paper_voice`.
2. `server.cfg`:

   ```cfg
   voice_internal
   ensure paper_voice
   ```

   Remove `setr sv_mumble true` if you have it. With it, clients can join and listen to any channel.
3. Restart the server. The console prints `[voice] ready (...)`.

If nobody can be heard, check that voice chat is enabled for the server (`set sv_voiceChat true`) and that the
players have voice chat turned on in the game settings.

## Keys and commands

| | Default | |
|---|---|---|
| Talk | game setting (push-to-talk **N**, or voice activation) | |
| Change speaking range | **F11** | |
| Radio: talk | hold **left Alt**, speak after the tone | |
| Mute microphone | `/mute` (no default key) | radio push-to-talk still works |
| Radio frequency | `/radio 12`, `/radio 0` = off | only with `clientRadio = true` |
| Volume of the radio tones | `/radiotones 0` … `/radiotones 100` | per player |
| Server mute (admins) | `voicemute <id>` | `add_ace group.admin command.voicemute allow` |

Players rebind keys under Settings → Key Bindings → FiveM.

## Configuration

Everything is in [`config.lua`](config.lua), with a comment per line. The two switches worth a decision:

```lua
clientRadio = true,   -- may clients ask for a radio frequency (/radio, client exports)?
clientCalls = true,   -- may clients join a call channel themselves?
```

`true` is how pma-voice works and keeps existing radio and phone scripts running. If your scripts set channels from
the **server** (`setPlayerRadio`, `setPlayerCall`), turn both off: then no client can choose a channel at all. With
`clientCalls = true` a call id that somebody guesses is a call they can join, exactly as with pma-voice.

## For developers

### Server exports

```lua
local voice = exports.paper_voice

voice:setPlayerRadio(source, 12)        -- 0 = radio off
voice:setPlayerCall(source, callId)     -- everybody with the same id talks to each other; 0 = hang up
voice:setCallSpeaker(source, true)      -- phone speaker
voice:setPlayerMuted(source, true)      -- server mute: silent everywhere, radio included
voice:setPlayerBlocked(source, 'gagged', true)   -- named block; silent while any block is set
voice:setRadioListen(source, false)     -- stay on the frequency without hearing it
voice:getPlayerState(source)            -- { mode, range, radio, call, muted, serverMuted, tx, listen, speaker, ready }
voice:getPlayersInRadioChannel(12)      -- { [serverId] = isTransmitting }
voice:addChannelCheck(1, function(source) return isPolice(source) end)   -- for client-chosen frequencies
voice:removeChannelCheck(1)
```

### Client exports

```lua
local voice = exports.paper_voice

voice:getState()            -- { on, mode, range, radio, call, muted, transmitting, receiving, speaker, talking }
voice:setMuted(true)
voice:setSpeaker(true)
voice:cycleRange()
voice:setFlag('weak', true)   -- your framework knows better than the game: 'weak' (downed), 'hands' (tied), 'dead' (silent)
voice:setRadioChannel(12)     -- only with clientRadio = true
voice:setCallChannel(4711)    -- only with clientCalls = true
```

### Client events (local)

| Event | Arguments | |
|---|---|---|
| `pvoice:client:state` | `data` | everything a HUD needs: `on, muted, blocked, talking, radio, rx, channel, level, levels, label, call, speaker, range` |
| `pvoice:client:mode` | `index` | speaking range changed |
| `pvoice:client:radioActive` | `on` | own transmission started / ended |
| `pvoice:client:radioReceive` | `serverId, on` | somebody on your frequency started / stopped transmitting |
| `pvoice:client:notify` | `message, kind` | hint for the player (busy, time limit ...) |

To draw your own indicator set `hud = false` and listen to `pvoice:client:state`.

### pma-voice compatibility

The manifest says `provide 'pma-voice'`, and the exports that scripts use most exist under the same names:

- server: `setPlayerRadio`, `setPlayerCall`, `addChannelCheck`, `removeChannelCheck`, `getPlayersInRadioChannel`
- client: `setRadioChannel`, `addPlayerToRadio`, `removePlayerFromRadio`, `setCallChannel`, `addPlayerToCall`,
  `removePlayerFromCall`, `setVoiceProperty('radioEnabled', false)`
- client events `pma-voice:setTalkingMode` and `pma-voice:radioActive`
- state bags `proximity`, `radioChannel`, `callChannel`

It is a subset, not a full replacement. `setRadioVolume` and `setCallVolume` are accepted and do nothing (see below).

## What the Enhanced voice API cannot do (yet)

- **No radio filter.** A voice on the radio sounds like a voice nearby; the tones and the static make the
  difference audible.
- **No volume per channel.** The game controls playback volume as a whole.
- **No listening in on somebody else's radio** when you stand next to them. That needs volume per listener.

These need a client-side voice API, which Cfx has announced. The engine is built so they can be added then.

## How it works

`engine/server.lua` holds all rules. It keeps one spatial channel per routing bucket for proximity, one flat
channel per radio frequency and one per call, and reconciles every player once a second: wrong instance, a voice
connection that came up late, a wanted frequency not joined yet. Empty channels are pooled and reused, because
channel ids are limited. `engine/client.lua` sends wishes and reports surroundings; it decides nothing.

What the client reports (closed vehicle, under water, downed, tied hands) only ever restricts. A modified client
that lies about it gains a normal speaking range, nothing more.

## Tests

The engine runs unchanged against a simulated server, with Lua 5.3 or newer, from the resource folder
(the test output is in German):

```
lua tests/server_engine_test.lua
lua tests/server_engine_test.lua kanaele    # server builds without SetPlayerVoiceProximityRange
lua tests/client_engine_test.lua
```

## How it was made

Paper Voice was written with the help of an AI coding assistant (Claude). The design decisions, the rules and the
testing on a game server are mine; a large part of the code and of this README was drafted by the assistant and
reviewed by me. If something looks wrong, open an issue.

## License

[MIT](LICENSE)
