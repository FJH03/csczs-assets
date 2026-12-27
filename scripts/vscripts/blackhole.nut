// 黑洞控制台用法（本地开图，用房主的准星）
// script_execute blackhole    // 进图后先执行一次。重新加载会关闭全局引力。
// script bh(1000)             // 在准星前方 1000 个地图单位处创建黑洞
// script bh(1000,32,3100)     // 依次是距离、视界半径、盘温（K）。空参 bh() 也用这组默认值。
//
// 吸积盘从黑洞中心量起，内缘在 3 倍视界半径（3R），可见外缘随盘温变化。
// 默认 R=32、盘温 3100 K 时，外缘在 12R（384 个地图单位），从 9R 开始淡出。
// script printl(bh.dr(5000))  // 查看 5000 K 对应的外半径倍数，约 22.75
//
// 瞄准黑色阴影后，按需执行一行。多个黑洞重叠时选最近的一个。
// script bh.r=48              // 改视界半径（地图单位），吸积盘和引力范围跟着缩放
// script bh.t=25000           // 盘温限定在 1000～10000000 K，越界取最近的端点。设置后重算外缘和厚度
// script bh.o=18              // 手动设外半径为 18R（须大于 3）。下次设置 bh.t 恢复自动
// script bh.dk=0              // 隐藏吸积盘，保留盘温。设为 1 恢复显示
// 新建黑洞和设置 bh.t 时，引擎自动按 sqrt(t / 3100) 计算厚度倍率，限制在 1 到 2。
// script bh.dh=1.5            // 手动倍率支持小数，低于 1 取 1，高于 2 取 2。下次设置 bh.t 恢复自动
// script bh.set({t=6200,dh=1}) // 同时指定时以手动值为准。隐藏吸积盘请用 bh.dk=0
// script bh.ds=-1             // 反转吸积盘旋向，设为 1 恢复默认方向
// script bh.d=600             // 移到准星前方 600 个地图单位处
// script bh.p=Vector(0,0,128) // 移到指定世界坐标，与 d 二选一
// script bh.del()             // 删除瞄准的黑洞
//
// 角度用度数，单独设置一项会保留另外两项。
// script bh.x=15              // 绕 X 轴翻滚
// script bh.y=45              // 绕 Y 轴俯仰
// script bh.z=90              // 绕 Z 轴偏航
// script bh.set({x=0,y=0,z=0})          // 三个角度同时归零
// script bh.set({dk=1,dh=1.5,ds=-1,y=45,z=90}) // 一次改多项
//
// 全局开关，无需瞄准，对现有和新建的黑洞都生效。
// script bh.g=1               // 开启引力和吞噬，影响存活玩家、Bot 和掉落武器
// script bh.g=0               // 只保留视觉效果（默认）

// 只对有限数值取边界。无穷大或 NaN 自减后不等于 0。
local ClampDiskValue = function(key, value, low, high)
{
    if ((typeof value != "integer" && typeof value != "float") || value - value != 0)
    {
        printl("bh: " + key + " must be a finite number")
        return null
    }
    return value < low ? low : (value > high ? high : value)
}

// 新建、调温和 bh.dr 查询共用同一组盘温限制（K）。
local DiskTemperature = function(value) : (ClampDiskValue)
{
    return ClampDiskValue("t", value, 1000, 10000000)
}

// 根据已限定的峰值温度估算可见外半径，返回视界半径的倍数。
local DiskRadius = function(temperature)
{
    // 沿用着色器的薄盘温度分布。令 x = sqrt((49/12) / r)，归一化辐射通量为 x⁶(7-6x)。
    // 3100 K 时沿用原来 12R 的外缘，该处通量为 0.13790144，局部温度约 1889 K。
    local ratio = 3100.0 / temperature
    local weight = ratio * ratio * ratio * ratio
    local cutoff = 0.13790144 * weight
    // 高温时着色器按峰值调低曝光。原外缘最亮通道的线性亮度约为 0.018615，
    // 代入高温曝光公式 3F/(1+3F)，得到等亮度通量 F ≈ 0.00632262。
    if (weight < 1.0)
        cutoff += 0.00632262 * (1.0 - weight)

    // 低于可见阈值时，将残余暗环平滑缩回内缘，避免盘面突然消失。
    if (cutoff >= 1.0)
        return 3.0 + (49.0 / 12.0 - 3.0) / cutoff

    // 峰值在 49/12 R。只取峰值外侧随半径单调降温的解。
    local lo = 0.0
    local hi = 1.0
    for (local i = 0; i < 18; ++i)
    {
        local x = (lo + hi) * 0.5
        local x3 = x * x * x
        if (x3 * x3 * (7.0 - 6.0 * x) < cutoff)
            lo = x
        else
            hi = x
    }
    local root = (lo + hi) * 0.5
    return (49.0 / 12.0) / (root * root)
}

local QueryDiskRadius = function(t) : (DiskTemperature, DiskRadius)
{
    local temperature = DiskTemperature(t)
    return temperature == null ? null : DiskRadius(temperature)
}

local WithBlackHoleAim = function(action)
{
    if (Entities.FindByName(null, "!player") == null)
        return printl("BlackHole: no player in slot 1")

    // CS:S 会清掉玩家模型的俯仰角。用眼睛的位置和朝向取准星射线，
    // 两端使用同一个参照物，得到的就是世界坐标。
    local aim = Entities.CreateByClassname("logic_measure_movement")
    local name = UniqueString("bh_aim")
    aim.__KeyValueFromString("targetname", name)
    aim.__KeyValueFromString("target", name)
    aim.__KeyValueFromString("TargetReference", name)
    aim.__KeyValueFromInt("MeasureType", 1)
    aim.ValidateScriptScope()
    aim.GetScriptScope().ReadAim <- function() : (action)
    {
        EntFireByHandle(self, "Kill", "", 0.0, null, null)
        action(self.GetOrigin(), self.GetForwardVector())
    }

    EntFireByHandle(aim, "SetMeasureReference", name, 0.0, null, null)
    EntFireByHandle(aim, "SetMeasureTarget", "!player", 0.0, null, null)
    EntFireByHandle(aim, "Enable", "", 0.0, null, null)
    // 等下一个服务器 tick 完成首次测量，再读取准星方向。
    EntFireByHandle(aim, "CallScriptFunction", "ReadAim", FrameTime() + 0.01, null, null)
}

local console = {}
console._call <- function(env, distance = 1000, radius = 32, temperature = 3100) : (WithBlackHoleAim, DiskTemperature, DiskRadius)
{
    if (distance <= 0 || radius <= 0)
        return printl("BlackHole: distance and radius must be positive")

    temperature = DiskTemperature(temperature)
    if (temperature == null)
        return
    local outerRadius = DiskRadius(temperature)

    WithBlackHoleAim(function(eye, direction) : (distance, radius, temperature, outerRadius)
    {
        local hole = Entities.CreateByClassname("env_blackhole")
        if (hole == null)
            return printl("BlackHole: could not create env_blackhole")

        hole.__KeyValueFromString("targetname", "grav")
        hole.__KeyValueFromFloat("radius", radius.tofloat())
        hole.__KeyValueFromFloat("temperature", temperature.tofloat())
        hole.__KeyValueFromFloat("diskouterradius", outerRadius)
        // 按指定距离直接放置，可以悬空，也可以穿过墙面。
        hole.SetOrigin(eye + direction * distance.tofloat())
        hole.ValidateScriptScope()
        hole.GetScriptScope().blackHoleRadius <- radius.tofloat()
    })
}

local WithAimedBlackHole = function(action) : (WithBlackHoleAim)
{
    WithBlackHoleAim(function(eye, direction) : (action)
    {
        local nearest = null
        local bestDistance = null
        local hole = null
        while ((hole = Entities.FindByClassname(hole, "env_blackhole")) != null)
        {
            local offset = hole.GetOrigin() - eye
            local distance = offset.Norm()
            if (nearest != null && distance >= bestDistance)
                continue

            // 用视线夹角的余弦判断准星是否落在阴影内。脚本不知道半径时，
            // 例如地图直接放置的黑洞，先用中心周围 1 度作为选取范围。
            local scope = hole.GetScriptScope()
            local threshold = cos(PI / 180.0)
            if (scope != null && scope.rawin("blackHoleRadius"))
            {
                local radius = scope.blackHoleRadius
                local u = distance <= radius ? 1.0 : radius / distance
                threshold = (1.0 - 1.5 * u) * sqrt(1.0 + 3.0 * u)
            }
            if (direction.Dot(offset) < threshold)
                continue

            nearest = hole
            bestDistance = distance
        }

        if (nearest == null)
            return printl("BlackHole: no black hole under the crosshair")

        action(nearest, eye, direction)
    })
}

// 单项赋值和 bh.set 只接受这些简写。全局引力 g 单独处理。
local fields = { r=1, t=1, o=1, dk=1, dh=1, ds=1, d=1, p=1, x=1, y=1, z=1 }
local SetBlackHole = function(options) : (WithAimedBlackHole, DiskTemperature, DiskRadius, ClampDiskValue, fields)
{
    if (typeof options != "table" || !options.len())
        return printl("Usage: bh.set({r=48, t=25000, dk=1, dh=1.5, ds=-1})")
    foreach (key, value in options)
        if (!fields.rawin(key))
            return printl("bh: unknown key " + key + ". Use r, t, o, dk, dh, ds, d, p, x, y, z")
    if ("ds" in options && options.ds != 1 && options.ds != -1)
        return printl("bh: ds must be 1 or -1")
    if (("r" in options && options.r <= 0) || ("d" in options && options.d <= 0))
        return printl("bh: d and r must be positive")
    if ("o" in options && options.o <= 3)
        return printl("bh: o must be greater than 3")
    if ("p" in options && "d" in options)
        return printl("bh: use either p or d")

    // 准星在下一个 tick 读取，先保存本次参数。手动指定的 o 和 dh 优先于盘温推算值。
    local props = clone options
    if ("dh" in props)
    {
        props.dh = ClampDiskValue("dh", props.dh, 1, 2)
        if (props.dh == null)
            return
    }
    if ("t" in props)
    {
        props.t = DiskTemperature(props.t)
        if (props.t == null)
            return
        if (!("o" in props))
            props.o <- DiskRadius(props.t)
    }
    WithAimedBlackHole(function(hole, eye, direction) : (props)
    {
        // 通过实体输入同步画面。脚本另存视界半径，供选取和引力计算使用。
        if ("r" in props)
        {
            EntFireByHandle(hole, "SetRadius", props.r.tostring(), 0.0, null, null)
            hole.ValidateScriptScope()
            hole.GetScriptScope().blackHoleRadius <- props.r.tofloat()
        }
        // SetTemperature 会恢复自动厚度，必须先于 SetDiskHeight 发送。
        if ("t" in props)
            EntFireByHandle(hole, "SetTemperature", format("%.9g", props.t), 0.0, null, null)
        if ("o" in props)
            EntFireByHandle(hole, "SetDiskOuterRadius", props.o.tostring(), 0.0, null, null)
        if ("dk" in props)
            EntFireByHandle(hole, "SetDisk", props.dk ? "1" : "0", 0.0, null, null)
        if ("dh" in props)
            EntFireByHandle(hole, "SetDiskHeight", format("%.9g", props.dh), 0.0, null, null)
        if ("ds" in props)
            EntFireByHandle(hole, "SetDiskSpin", props.ds.tostring(), 0.0, null, null)
        if ("x" in props || "y" in props || "z" in props)
        {
            // Source 的角度向量按俯仰、偏航、翻滚排列，对应 Y、Z、X 轴。
            local angles = hole.GetAngles()
            local pitch = "y" in props ? props.y : angles.x
            local yaw = "z" in props ? props.z : angles.y
            local roll = "x" in props ? props.x : angles.z
            hole.SetAngles(pitch, yaw, roll)
        }
        if ("d" in props)
            hole.SetOrigin(eye + direction * props.d.tofloat())
        if ("p" in props)
            hole.SetOrigin(props.p)
    })
}

local RemoveBlackHole = function() : (WithAimedBlackHole)
{
    WithAimedBlackHole(function(hole, eye, direction)
    {
        hole.Destroy()
    })
}

// 掉落武器由 VPhysics 模拟。SetVelocity 只改实体速度，所以在武器中心
// 后方 4 个单位处施加无伤害冲量。施力前再确认武器没被捡走。
local PushWeapon = function()
{
    if (!active || activator == null || !impulses.rawin(activator) ||
        activator.GetOwner() != null || activator.GetMoveParent() != null)
        return false

    local dir = impulses[activator]
    local speed = dir.Norm()
    if (speed == 0)
        return false
    self.SetAbsOrigin(activator.GetCenter() - dir * 4.0)
    // 按 4 kg 武器估算。1.6 补偿距离衰减（4 / 2.5），每点强度提供 300 单位冲量。
    self.__KeyValueFromFloat("magnitude", 1.6 + speed / 75.0)
    return true
}

local GravityTick = function()
{
    // 关闭引力后，由已排队的最后一次回调移除控制器。
    if (!active)
        return EntFireByHandle(self, "Kill", "", 0.0, null, null)

    local holes = []
    local hole = null
    while ((hole = Entities.FindByClassname(hole, "env_blackhole")) != null)
    {
        local s = hole.GetScriptScope()
        // 地图放置的黑洞默认按半径 32 计算。用 bh.r 设置后按新半径计算。
        local r = s != null && s.rawin("blackHoleRadius") ? s.blackHoleRadius : 32.0
        local gm = 100000000.0 * r // 引力强度随半径成正比
        // 潮汐力按玩家身体两端的加速度差估算，身长取 64，致死阈值取 800000。
        // 由 2 × GM × 身长 / 距离³ 反推致死距离。这里用原始引力，不受移动限速影响。
        local tidal = pow(2.0 * gm * 64.0 / 800000.0, 1.0 / 3.0)
        local capture = tidal > r ? tidal : r // 玩家致死半径至少覆盖视界
        holes.append({center = hole.GetOrigin(), radius = r, gm = gm, capture = capture})
    }

    local dt = Time() - lastTime
    lastTime = Time()
    local previous = positions
    positions = {}
    impulses = {}
    // 有黑洞时每 25 毫秒更新，空闲时每 100 毫秒检查。卡顿时单次最多推进 50 毫秒。
    EntFireByHandle(self, "CallScriptFunction", "GravityTick", holes.len() ? 0.025 : 0.1, null, null)
    if (!holes.len() || dt <= 0.0)
        return
    if (dt > 0.05)
        dt = 0.05

    foreach (pattern in ["player", "weapon_*"])
    {
        local player = pattern == "player"
        local body = null
        while ((body = Entities.FindByClassname(body, pattern)) != null)
        {
            if (player)
            {
                if (body.GetTeam() < 2 || body.GetHealth() <= 0 || dead.rawin(body))
                    continue
                if (body.EyePosition().z <= body.GetOrigin().z)
                    continue
            }
            else if (body.GetOwner() != null || body.GetMoveParent() != null)
                continue

            local pos = body.GetCenter()
            local step = previous.rawin(body) ? pos - previous[body] : Vector(0,0,0)
            local step2 = step.LengthSqr()
            local halfHeight = player ? body.GetBoundingMaxs().z * 0.5 : 0.0
            local pull = Vector(0,0,0)
            local captured = false
            foreach (h in holes)
            {
                local dir = h.center - pos
                // 取上次位置到当前位置这段路上离黑洞最近的点，避免高速穿过视界而漏判。
                // 单次位移达到 128 时按传送处理，只检查当前位置。
                local near = dir
                if (step2 > 0 && step2 < 128.0 * 128.0)
                {
                    local t = -dir.Dot(step) / step2
                    if (t > 0)
                        near = dir + step * (t > 1.0 ? 1.0 : t)
                }
                // 武器看中心是否进入视界。玩家身体碰到视界，或中心进入潮汐致死范围，都会死亡。
                local z = fabs(near.z) - halfHeight
                if (near.Length2DSqr() + (z > 0 ? z*z : 0) <= h.radius * h.radius ||
                    (player && near.LengthSqr() <= h.capture * h.capture))
                {
                    captured = true
                    break
                }

                // 每个黑洞只吸引 48 倍视界半径内的物体。Norm 返回距离，同时把 dir 变成单位方向。
                local distance = dir.Norm()
                if (distance > 48.0 * h.radius)
                    continue
                // 单个黑洞的加速度按距离平方反比衰减，上限 18000，再按方向叠加。
                local accel = h.gm / (distance * distance)
                pull += dir * (accel > 18000.0 ? 18000.0 : accel)
            }

            if (captured)
            {
                // 玩家走游戏原有的伤害和死亡流程，只有掉落武器才直接删除。
                if (player)
                    EntFireByHandle(body, "SetHealth", "0", 0.0, null, self)
                else
                    EntFireByHandle(body, "Kill", "", 0.0, null, self)
                continue
            }
            if (pull.LengthSqr() == 0)
                continue

            positions[body] <- pos
            if (player)
            {
                local v = body.GetVelocity()
                local next = v + pull * dt
                // Source 会清掉贴地时不超过 250 的向上速度。引力足够强时给 260 让玩家离地。
                if (v.z == 0 && pull.z > 800.0 && next.z < 260.0)
                    next.z = 260.0
                // 保留原有切向速度，所以玩家能绕着黑洞转。总速度限制在每秒 1800 个单位。
                local speed = next.Length()
                if (speed > 1800.0)
                    next *= 1800.0 / speed
                body.SetVelocity(next)
            }
            else
            {
                // 反向抵消一部分位移，给掉落武器加阻尼。
                impulses[body] <- pull * dt - step * 5.0
                EntFireByHandle(self, "Explode", "", 0.0, body, self)
            }
        }
    }
}

// 所有黑洞共用一个控制器。
local gravity = { listener = null, scope = null }
local StartGravity = function(event) : (gravity, GravityTick, PushWeapon)
{
    if (gravity.scope != null)
        gravity.scope.active = false
    local controller = Entities.CreateByClassname("env_physexplosion")
    controller.__KeyValueFromInt("spawnflags", 1) // 只施加冲量，不造成爆炸伤害
    controller.__KeyValueFromString("targetentityname", "!activator")
    controller.__KeyValueFromFloat("radius", 8.0)
    controller.ValidateScriptScope()
    local s = controller.GetScriptScope()
    gravity.scope = s
    s.active <- true
    s.GravityTick <- GravityTick
    s.InputExplode <- PushWeapon
    s.positions <- {}
    s.impulses <- {}
    s.lastTime <- Time()
    // 死亡观战时也可能有 1 点血。用死亡和出生事件区分观战者与残血玩家。
    s.dead <- {}
    ListenToGameEvent("player_death", function(e)
    {
        local p = GetPlayerFromUserID(e.userid)
        if (p != null)
            dead[p] <- true
    }, s)
    ListenToGameEvent("player_spawn", function(e)
    {
        local p = GetPlayerFromUserID(e.userid)
        if (p != null && dead.rawin(p))
            delete dead[p]
    }, s)
    EntFireByHandle(controller, "CallScriptFunction", "GravityTick", 0.025, null, null)
}

local SetGravity = function(enabled) : (gravity, StartGravity)
{
    if (enabled && gravity.listener == null)
    {
        // 换回合会清掉控制器和定时回调，下一回合开始时重新创建。
        gravity.listener = ListenToGameEvent("round_start", StartGravity)
        StartGravity(null)
    }
    else if (!enabled && gravity.listener != null)
    {
        StopListeningToGameEvent(gravity.listener)
        gravity.listener = null
        gravity.scope.active = false
        gravity.scope = null
    }
}

// 单项赋值只转发参数，每次都重新选取黑洞。
console._set <- function(key, value) : (SetGravity, SetBlackHole)
{
    if (key == "g")
        return SetGravity(value)
    SetBlackHole({[key] = value})
}

// 替换 bh 前关闭旧监听，避免重载后重复施力。
if ("bh" in this)
    bh.g = 0
bh <- { del = RemoveBlackHole, set = SetBlackHole, dr = QueryDiskRadius }
delegate console : bh
