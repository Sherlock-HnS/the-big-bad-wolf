AddCSLuaFile()

if not pcall(require, "pk_pills") then
    if SERVER then
        hook.Add("PlayerInitialSpawn", "pk_pill_extfail_cl", function(ply)
            if game.SinglePlayer() or ply:IsListenServerHost() then
                ply:SendLua(
                'notification.AddLegacy("One or more pill extensions failed to load. Did you forget to install Parakeet\'s Pill Pack?",NOTIFY_ERROR,30)')
            end
        end)
        hook.Add("Initialize", "pk_pill_extfail_sv", function()
            print("[ALERT] One or more pill extensions failed to load. Did you forget to install Parakeet's Pill Pack?")
        end)
    end
    return
end

-- Nomes exclusivos deste addon: um canal genérico pode ser sobrescrito por
-- outro pill pack, já que cada canal só aceita um net.Receive.
local CAMERA_NET = "hns_bigbadwolf_jumpcam"
local CAMERA_HOOK = "hns_bigbadwolf_jumpcam"

if SERVER then
    util.AddNetworkString(CAMERA_NET)
end

include("include/wolf.lua")

if CLIENT then
    local BLEND_TIME = 0.25
    local MAX_TIME = 8 -- trava de segurança caso a mensagem de desligar não chegue

    net.Receive(CAMERA_NET, function()
        local puppet = net.ReadEntity()

        if not net.ReadBool() then
            hook.Remove("CalcView", CAMERA_HOOK)
            return
        end

        local start = RealTime()
        local attachment

        hook.Add("CalcView", CAMERA_HOOK, function(ply, pos, angles)
            local elapsed = RealTime() - start

            if elapsed > MAX_TIME or not ply:Alive() or not IsValid(puppet) then
                hook.Remove("CalcView", CAMERA_HOOK)
                return
            end

            if not attachment or attachment <= 0 then
                attachment = puppet:LookupAttachment("camera")
            end

            local cam = attachment > 0 and puppet:GetAttachment(attachment)
            if not cam then return end

            local progress = math.min(elapsed / BLEND_TIME, 1)

            return {
                origin = LerpVector(progress, pos, cam.Pos),
                angles = LerpAngle(progress, angles, cam.Ang),
                fov = 80,
                drawviewer = false,
            }
        end)
    end)
end
