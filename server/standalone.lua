-- Paper Voice · standalone server part: what a server without a framework integration needs around the engine.

-- /voicemute <id>: server mute on / off. Restricted command: allow it with
--   add_ace group.admin command.voicemute allow
RegisterCommand('voicemute', function(source, args)
    local target = tonumber(args[1] or '')
    if not target or GetPlayerName(tostring(target)) == nil then
        print('[voice] usage: voicemute <server id>')
        return
    end
    local state = PaperVoice.getPlayerState(target)
    local muted = not (state and state.serverMuted)
    PaperVoice.setPlayerMuted(target, muted)
    local line = ('[voice] %s (%d) is %s'):format(GetPlayerName(tostring(target)), target, muted and 'muted' or 'no longer muted')
    print(line)
    if source > 0 then TriggerClientEvent('chat:addMessage', source, { args = { 'Voice', line } }) end
end, true)

-- pma-voice names that scripts commonly call but that have no meaning here: accept them quietly.
exports('setPlayerRadioName', function() end)
exports('updateRoutingBucket', function() end)   -- routing buckets are followed automatically
