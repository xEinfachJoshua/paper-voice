-- Paper Voice configuration. Loaded on the server and on the clients, so keep secrets out of it.
-- Every value is optional; delete a line and the default applies.

PaperVoiceConfig = {
    locale = 'en',             -- 'en' or 'de'

    -- Speaking ranges in metres, in the order the range key cycles through them.
    -- Add `label = 'Text'` to name a range yourself.
    ranges = {
        { id = 'whisper', meters = 2.0 },
        { id = 'normal', meters = 8.0 },
        { id = 'shout', meters = 20.0 },
    },
    defaultRange = 2,

    -- Realism
    vehicleRange = 3.0,        -- inside a closed vehicle (windows up, doors shut) you are heard this far at most; 0 = off
    megaphoneRange = 50.0,     -- vehicle loudspeaker in the front seats of emergency vehicles (extra step on the range key); 0 = off
    underwaterMute = true,     -- nobody speaks under water
    gameDeath = 'weak',        -- GTA's own death counts as: 'weak' (see weakMode), 'dead' (silent) or 'ignore'
    weakMode = 'whisper',      -- a downed player: 'whisper' (shortest range only), 'mute' or 'normal'
    weakRadio = false,         -- may a downed player still transmit on the radio?

    -- Radio
    radioSingleTalker = true,  -- one speaker per frequency; a second push-to-talk gets the busy tone
    radioMaxSeconds = 45,      -- longest transmission in one go; 0 = unlimited
    radioHandsFree = false,    -- false: no radio with tied hands
    maxRadioChannel = 999,

    -- Phone
    speakerRange = 3.0,        -- phone speaker: whoever stands this close listens in; 0 = off

    -- Who decides about channels?
    -- true  = clients may ask for a channel (pma-voice style: /radio, client exports, addChannelCheck decides).
    -- false = only your server scripts set channels (exports setPlayerRadio / setPlayerCall). Safer: use it when
    --         your radio and phone resources call the server exports.
    clientRadio = true,
    clientCalls = true,

    stateBags = true,          -- publish proximity / radioChannel / callChannel as player state bags (pma-voice names)

    -- Client
    keyRadio = 'LMENU',        -- default keys; every player can rebind them in the FiveM key bindings
    keyRange = 'F11',
    keyMute = '',              -- empty = no default key (the command /mute always works)
    sfxCommand = 'radiotones', -- /radiotones 0-100: volume of the radio tones, per player
    rangeMarker = true,        -- show a ring on the ground for a moment when the range changes
    hud = true,                -- built-in indicator; set false if your HUD listens to 'pvoice:client:state'

    debug = false,
}
