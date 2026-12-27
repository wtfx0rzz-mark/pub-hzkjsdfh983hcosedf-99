"""Exercise movement arbitration using the actual teleport, fly, and revive helpers."""
import os
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
auto = (REPO / "auto.lua").read_text()
player = (REPO / "player.lua").read_text()
revive = (REPO / ("debug.lua" if (REPO / "debug.lua").exists() else "player.lua")).read_text()
def section(source, start, end):
    a = source.index(start)
    return source[a:source.index(end, a)]
parts = {
    "MOVEMENT": section(auto, "        local function movementToken()", "        local function hrp()"),
    "STREAM": section(auto, "        local function requestStreamAt(", "        local function snapshotCollide()"),
    "STICKY": section(auto, "        local function teleportSticky(", "        local function waitUntilGroundedOrMoving("),
    "FLY": section(player, "    local function startMobileFly()", "    local function stopMobileFly()"),
    "REVIVE_HELPERS": section(revive, "    local function reviveMovementToken()", "    local function triggerPrompt("),
    "REVIVE": section(revive, "    local function tryReviveOne(", "    local function runRevivePass()"),
}
a = auto.index("        local function startRollbackWatch(")
b = auto.index("        local function ", a + len("        local function "))
parts["ROLLBACK"] = auto[a:b]
code = r"""
local function newVector()
    local v
    v=setmetatable({Magnitude=0}, {
        __add=function() return v end, __sub=function() return v end,
        __mul=function() return v end, __unm=function() return v end,
    })
    v.Position=v
    return v
end
local function teleportFixture()
    local scheduler=newScheduler()
    local task=scheduler.task
    local os={clock=scheduler.clock}
    local C={State={}}
    local vector=newVector()
    local Vector3={new=function() return vector end}
    local root={Position=vector}
    local hum={MoveDirection=vector}
    local count={moves=0,restore=0,disable=0,stream=0}
    local character={}
    function character:PivotTo() count.moves+=1 end
    local lp={Character=character,GameplayPaused=false}
    local function hrp() return root end
    local function hum() return {MoveDirection=vector} end
    local function typeof() return "Vector3" end
    local Run={Heartbeat={Wait=function() task.wait(.02) end}}
    local WS={}
    local streamDelay=0
    function WS:RequestStreamAroundAsync()
        count.stream+=1
        if streamDelay>0 then task.wait(streamDelay) end
    end
    local STREAM_TIMEOUT=1
__MOVEMENT__
__STREAM__
    local function snapshotCollide() return {} end
    local function setCollideAll(value)
        if value then count.restore+=1 else count.disable+=1 end
    end
    local function isNoclipNow() return false end
    local function zeroAssembly() end
    local rollbackThread,rollbackCF
    local ROLLBACK_IDLE_S,MIN_MOVE_DIST=30,2
__ROLLBACK__
    local TELEPORT_UP_NUDGE,STICK_DURATION,STICK_EXTRA_FR,STICK_CLEAR_VEL=.05,.35,2,true
__STICKY__
    local function evade(value)
        C.State.EvasiveMovementActive=value
        C.State.EvasiveMovementEpoch=(C.State.EvasiveMovementEpoch or 0)+1
    end
    return {scheduler=scheduler,count=count,evade=evade,
        delayStreams=function(value) streamDelay=value end,
        sticky=function() task.spawn(function() teleportSticky(vector,false) end) end,
        rollback=function() startRollbackWatch(vector) end}
end

local function flyFixture()
    local C={State={}}
    local UIS={TouchEnabled=true}
    local vector=newVector()
    local Vector3={zero=vector}
    local root={}
    local hum={}
    local camera={CFrame={RightVector=vector,LookVector=vector}}
    local workspace={CurrentCamera=camera}
    local RunService={RenderStepped=newSignal()}
    local FLYING,flyMovementSuspended=false,false
    local bodyVelocity,bodyGyro,flyRenderConn
    local flySpeed=3
    local cachedControlOk=true
    local cachedControlModule={GetMoveVector=function() return vector end}
    vector.X=0 vector.Z=0
    local function typeof() return "Vector3" end
    local function hrp() return root end
    local function humanoid() return hum end
    local function cacheControlModule() end
    local count={created=0,destroyed=0}
    local function ensureBodyMovers(r)
        count.created+=1
        bodyVelocity={Parent=r} bodyGyro={Parent=r}
    end
    local function clearInstance(value) if value then count.destroyed+=1 end end
    local function disconnectConn(conn) if conn then conn:Disconnect() end end
__FLY__
    return {start=startMobileFly,frame=function() RunService.RenderStepped:Fire() end,
        state=C.State,hum=hum,count=count,flying=function() return FLYING end,
        movers=function() return bodyVelocity,bodyGyro end}
end

local function reviveFixture()
    local scheduler=newScheduler()
    local task=scheduler.task
    local os={clock=scheduler.clock}
    local C={State={}}
    local lp={Character={}}
__REVIVE_HELPERS__
    local count={moves=0,returns=0,prompts=0}
    local AR_InProgress={}
    local AR_MAX_ATTEMPTS,AR_CONFIRM_WAIT,AR_CONFIRM_STEP,AR_STAY_SEC=3,.1,.02,.2
    local function recomputeHealingAvailable() return true end
    local function findRevivePrompt() return {} end
    local function bodyGoneForPlayer() return count.prompts>0 end
    local function teleportNearBody() count.moves+=1 return true end
    local function teleportToCF() count.returns+=1 return true end
    local function triggerPrompt() count.prompts+=1 return true end
__REVIVE__
    local result
    return {scheduler=scheduler,count=count,
        start=function() task.spawn(function() result=tryReviveOne({UserId=1},{Parent=true},{}) end) end,
        evade=function(value)
            C.State.EvasiveMovementActive=value
            C.State.EvasiveMovementEpoch=(C.State.EvasiveMovementEpoch or 0)+1
        end,
        busy=function() return AR_InProgress[1] end,
        result=function() return result end}
end

local passed=0
local function test(name,fn)
    local ok,err=pcall(fn)
    assert(ok,name..": "..tostring(err))
    passed+=1 print("PASS "..name)
end
test("streaming teleport cannot act after brief evasive ownership",function()
    local f=teleportFixture()
    f.delayStreams(.02); f.sticky()
    f.scheduler.runFor(.01)
    f.evade(true); f.evade(false)
    f.scheduler.runFor(1)
    assert(f.count.moves==0 and f.count.disable==0)
end)
test("sticky teleport restores collision when evasion interrupts",function()
    local f=teleportFixture()
    f.sticky(); f.scheduler.runFor(.01)
    local moves=f.count.moves
    assert(moves>0 and f.count.disable==1)
    f.evade(true); f.scheduler.runFor(1)
    assert(f.count.moves==moves and f.count.restore==1)
end)
test("old rollback cannot return after evasion ends",function()
    local f=teleportFixture()
    f.rollback(); f.scheduler.runFor(.01)
    f.evade(true); f.evade(false); f.scheduler.runFor(31)
    assert(f.count.moves==0 and f.count.disable==0)
end)
test("fly suspends its forces and resumes without changing desired mode",function()
    local f=flyFixture()
    f.start(); f.frame()
    assert(f.flying() and f.hum.PlatformStand and f.count.created==1)
    f.state.EvasiveMovementActive=true; f.frame()
    local v,g=f.movers()
    assert(not v and not g and not f.hum.PlatformStand and f.flying())
    f.state.EvasiveMovementActive=false; f.frame()
    v,g=f.movers()
    assert(v and g and f.hum.PlatformStand and f.count.created==2 and f.flying())
end)
test("starting fly during evasion creates no active forces",function()
    local f=flyFixture()
    f.state.EvasiveMovementActive=true
    f.start(); f.frame()
    assert(f.count.created==0 and f.flying())
    f.state.EvasiveMovementActive=false; f.frame()
    assert(f.count.created==1)
end)
test("revive interruption clears busy state without stale return teleport",function()
    local f=reviveFixture()
    f.start(); f.scheduler.runFor(.01)
    f.evade(true); f.evade(false); f.scheduler.runFor(1)
    assert(f.count.moves==1 and f.count.prompts==0 and f.count.returns==0)
    assert(not f.busy() and f.result()==false)
end)
test("ordinary revive still returns to its starting location",function()
    local f=reviveFixture()
    f.start(); f.scheduler.runFor(1)
    assert(f.count.moves==1 and f.count.prompts==1 and f.count.returns==1)
    assert(not f.busy() and f.result()==true)
end)
print(string.format("%d movement arbitration integration scenarios passed",passed))
"""
for name, source in parts.items():
    code = code.replace("__" + name + "__", source)
scheduler = (HERE.parent / "chest_run/scheduler.luau").read_text()
with tempfile.TemporaryDirectory(prefix=".movement-tests-", dir=HERE) as temporary:
    path = Path(temporary) / "arbitration.luau"
    path.write_text(scheduler + "\n" + code)
    subprocess.run([os.environ.get("LUAU", "luau"), str(path)], check=True)
