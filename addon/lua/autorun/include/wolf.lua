AddCSLuaFile()

local CAMERA_NET = "hns_bigbadwolf_jumpcam"

local ATTACK_RADIUS = 200
local ATTACK_ORIGIN = Vector(0, 0, 50)
local VICTIM_OFFSET = 40
local KILL_DELAY = 4.8 -- casa com a sequência "kill" do modelo (~4,9 s)
local BLOOD_TIMES = { 2.2, 2.5, 3 }
local BLOOD_EFFECTS = { "bloodspray", "BloodImpact", "BloodSplash" }

-- Sem agarrar através de paredes do mapa. Testa o centro e os olhos da vítima
-- para não falhar quando só parte do corpo está coberta.
local function CanReach(ply, victim)
    local trace = { start = ply:EyePos(), mask = MASK_SOLID_BRUSHONLY }

    trace.endpos = victim:WorldSpaceCenter()
    if not util.TraceLine(trace).Hit then return true end

    trace.endpos = victim:EyePos()
    return not util.TraceLine(trace).Hit
end

local function SpawnBlood(ply, ent)
    if not (IsValid(ply) and IsValid(ent)) then return end
    local puppet = ent:GetPuppet()
    if not IsValid(puppet) then return end

    local data = EffectData()
    data:SetOrigin(ply:GetPos() + puppet:GetForward() * VICTIM_OFFSET + Vector(0, 0, 80))
    data:SetNormal(ent:GetAngles():Forward())
    data:SetMagnitude(3)
    data:SetScale(15)
    data:SetColor(0)
    data:SetFlags(3)

    for _, name in ipairs(BLOOD_EFFECTS) do
        util.Effect(name, data)
    end
end

-- ===== Sherlock HnS =====
-- Alvo, travas, revalidação e morte ficam por conta da Kill API.
-- Não retorna false ao errar: o cooldown de erro do killer (CdOnMiss) é
-- iniciado pela Abilities API só quando o uso não é cancelado.
local function HNSAttack(ply, ent)
    if not IsValid(ent) then return false end

    local victim = SherlockHNS.FindVictim(ply, ent:LocalToWorld(ATTACK_ORIGIN), ATTACK_RADIUS, {
        filter = function(v) return CanReach(ply, v) end,
    })
    if not IsValid(victim) then return end

    local startedAt = CurTime()

    return pk_pills.playHNSJumpscare(ply, ent, victim, KILL_DELAY, {
        camera = CAMERA_NET,
        offset = VICTIM_OFFSET,
        animation = "jumpscare",
        sound = "jumpscare",
        onStart = function()
            local prefix = "bigbadwolf_blood_" .. ent:EntIndex() .. "_"

            for i, delay in ipairs(BLOOD_TIMES) do
                timer.Create(prefix .. i, delay, 1, function() SpawnBlood(ply, ent) end)
            end

            return function()
                for i = 1, #BLOOD_TIMES do
                    timer.Remove(prefix .. i)
                end
            end
        end,
        onEnd = function()
            -- Terminou antes da hora (rodada acabou, force field etc.):
            -- interrompe a animação (devolve a velocidade) e o som.
            if CurTime() - startedAt >= KILL_DELAY - 0.1 or not IsValid(ent) then return end
            if ent.anim == "jumpscare" then ent.anim = nil end

            for _, snd in ipairs(ent.formTable.sounds.jumpscare) do
                ent:StopSound(snd)
            end
        end,
    })
end

-- ===== Sandbox / NPCs (fora do Sherlock HnS) =====
local function FindSandboxVictim(ply, ent)
    local center = ent:LocalToWorld(ATTACK_ORIGIN)
    local best, bestDist

    for _, v in ipairs(ents.FindInSphere(center, ATTACK_RADIUS)) do
        if v ~= ent and v ~= ply and not v.bigBadWolfGrabbed then
            local valid
            if v:IsPlayer() then
                valid = v:Alive() and v:Team() ~= TEAM_SPECTATOR
            else
                valid = (v:IsNPC() or v:IsNextBot()) and v:Health() > 0
            end

            if valid and CanReach(ply, v) then
                local dist = v:GetPos():DistToSqr(center)
                if not bestDist or dist < bestDist then best, bestDist = v, dist end
            end
        end
    end

    return best
end

local function SetCamera(victim, puppet, enabled)
    net.Start(CAMERA_NET)
    net.WriteEntity(IsValid(puppet) and puppet or NULL)
    net.WriteBool(enabled)
    net.Send(victim)
end

local function SpawnSandboxRagdoll(victim)
    local ragdoll = ents.Create("prop_ragdoll")
    if not IsValid(ragdoll) then return end

    ragdoll:SetModel(victim:GetModel())
    ragdoll:SetPos(victim:GetPos())
    ragdoll:SetAngles(victim:GetAngles())
    ragdoll:Spawn()

    for i = 0, ragdoll:GetPhysicsObjectCount() - 1 do
        local phys = ragdoll:GetPhysicsObjectNum(i)
        -- objeto físico e osso têm índices diferentes
        local matrix = victim:GetBoneMatrix(ragdoll:TranslatePhysBoneToBone(i))

        if IsValid(phys) and matrix then
            phys:SetPos(matrix:GetTranslation())
            phys:SetAngles(matrix:GetAngles())
            phys:Wake()
        end
    end

    SafeRemoveEntityDelayed(ragdoll, 5)
end

local function SandboxAttack(ply, ent)
    if ent.bigBadWolfAttacking then return end

    local victim = FindSandboxVictim(ply, ent)
    local puppet = ent:GetPuppet()
    if not (IsValid(victim) and IsValid(puppet)) then return end

    local isPlayer = victim:IsPlayer()
    local id = "bigbadwolf_grab_" .. ent:EntIndex()
    local timers = {}
    local done = false

    ent.bigBadWolfAttacking = true
    victim.bigBadWolfGrabbed = true

    -- Único ponto de limpeza: fim normal, vítima ou lobo removido/morto.
    local function Finish(kill)
        if done then return end
        done = true

        for _, name in ipairs(timers) do timer.Remove(name) end

        if IsValid(ent) then
            ent.bigBadWolfAttacking = nil
            ent:RemoveCallOnRemove(id)
        end
        if IsValid(ply) then ply:Freeze(false) end
        if not IsValid(victim) then return end

        victim.bigBadWolfGrabbed = nil

        if isPlayer then
            SetCamera(victim, puppet, false)
            victim:RemoveFlags(FL_NOTARGET)
            victim:Freeze(false)
            victim:DrawViewModel(true)
        else
            victim:NextThink(CurTime())
        end

        if kill and IsValid(ply) then
            if isPlayer and victim:Alive() then SpawnSandboxRagdoll(victim) end
            victim:TakeDamage(isPlayer and 999999 or 1e9, ply)
        end
    end

    local function After(delay, fn)
        local name = id .. "_" .. (#timers + 1)
        timers[#timers + 1] = name

        timer.Create(name, delay, 1, function()
            if IsValid(ply) and IsValid(ent) and IsValid(victim) then
                fn()
            else
                Finish(false)
            end
        end)
    end

    ent:CallOnRemove(id, function() Finish(false) end)

    if isPlayer then
        victim:Freeze(true)
        victim:AddFlags(FL_NOTARGET)
        victim:DrawViewModel(false)
        victim:SetActiveWeapon(NULL)
        SetCamera(victim, puppet, true)
    else
        -- congela o NPC adiando o próximo Think
        victim:NextThink(CurTime() + 1e9)
    end

    victim:SetPos(puppet:GetPos() + puppet:GetForward() * VICTIM_OFFSET)
    ply:Freeze(true)
    ent:PillAnim("jumpscare")
    ent:PillSound("jumpscare")
    victim:TakeDamage(1, ply)

    for _, delay in ipairs(BLOOD_TIMES) do
        After(delay, function()
            victim:TakeDamage(1, ply)
            SpawnBlood(ply, ent)
        end)
    end

    After(KILL_DELAY, function() Finish(true) end)
end

pk_pills.packStart("Foxymations", "Foxymations", "icon/foxy_mations.png")

-- Ícone da pill: materials/pills/pill_bigbadwolf.png
pk_pills.register("pill_bigbadwolf", {
    printName = "The Big Bad Wolf",
    hnsHitbox = {}, -- Hitbox API: caixa = hull da pill (tiros redirecionados)
    type = "ply",

    model = "models/dark/wolf/bigbadwolf.mdl",
    modelScale = 50,

    anims = {
        default = {
            idle = "idle",
            walk = "walk",
            run = "run",
            crouch = "crouchidle",
            crouch_walk = "crouchwalk",
            attack = "kill",
            jumpscare = "kill",
            speed = "speed",
            dead = "dead",
            twerk = "twerk",
            BurntAlive = "BurntAlive",
        },
    },

    -- Manter "xy": as sequências não têm dados de movimento e, sem isso,
    -- o pill base acelera o playback para o limite (12x).
    movePoseMode = "xy",
    aim = {
        xPose = "aim_yaw",
        yPose = "aim_pitch",
        nocrosshair = true,
    },

    moveSpeed = {
        walk = 36,
        run = 560,
        ducked = 100,
    },
    jumpPower = 0,
    health = 250000,
    camera = { dist = 120 },
    noragdoll = true,

    -- Silencia o passo padrão; os passos do lobo vêm dos eventos do modelo
    -- (soundscripts em wolf_animsound.lua).
    muteSteps = true,

    sounds = {
        jumpscare = pk_pills.helpers.makeList("dark/wolf/kill#.mp3", 3),
    },

    -- Controles de Sandbox. No HnS são trocados por hnsAbilities.
    attack = {
        mode = "trigger",
        func = SandboxAttack,
    },
    reload = function(ply, ent)
        ent:PillAnim("speed", true)
    end,
}, function(form)
    -- Override manual: a auditoria não enxerga o KillWithDelay dentro do
    -- pk_pills.playHNSJumpscare.
    form.hnsKillAPI = true
    form.hnsAbilities = {
        { id = "attack", name = "Ataque",              key = IN_ATTACK, OnUse = HNSAttack },
        { id = "run",    name = "Animação de corrida", key = IN_RELOAD, OnUse = form.reload },
    }
    form.attack, form.reload = nil, nil
end)
