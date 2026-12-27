"""Run deterministic scenarios against source extracted from chestRun.lua."""
import os
from pathlib import Path
import subprocess
import tempfile

test_dir = Path(__file__).resolve().parent
repo_root = test_dir.parents[1]
s = (repo_root / "chestRun.lua").read_text()
scheduler = (test_dir / "scheduler.luau").read_text()
def between(a,b):
    return s[s.index(a):s.index(b,s.index(a))]
lifecycle=between('    local trackOn = false','    local function mainPart')
opening=between('    local function openChestOnce(attempt, op)','    local attemptedAt =')
runner=between('    local function startRun()','    ChestRunTab:Section')
skipping=between('    local SKIP_CHEST_RADIUS','    local function wireSkipButton')
stoptracking=between('    local function stopTracking()','    local function nextChestFromTracked')
constants=between('    local CHEST_WAIT_AFTER_TELEPORT_BEFORE_OPEN','    local UID_OPEN_KEY')
template=r'''
local function newHarness()
    local scheduler = newScheduler()
    local task = scheduler.task
    local os = { clock = scheduler.clock }
    local alive = true
    local Enum = {HumanoidStateType={Dead="Dead"}}
    local C = {State = {Toggles = {}}}
    local lp = {CharacterAdded = newSignal(), CharacterRemoving = newSignal()}
    local function character()
        local hum = {Health=100, Died=newSignal(), HealthChanged=newSignal(),StateChanged=newSignal(),state="Running"}
        function hum:GetState() return self.state end
        local ch = {Parent=true, ChildAdded=newSignal(), humanoid=hum, root={Parent=true}}
        function ch:FindFirstChildOfClass() return self.humanoid end
        function ch:FindFirstChild() return self.root end
        return ch
    end
    lp.Character = character()
    local function bind(c) return c end
    __LIFECYCLE__
    __CONSTANTS__
    trackOn = true
    local UID_OPEN_KEY = "1Opened"
    local metrics={teleports=0,prompts=0,polls=0,removed=0,maxActive=0,active=0}
    local pos = setmetatable({}, {__add=function(a) return a end, __sub=function() return {Magnitude=0} end})
    local chest={Parent=true,pos=pos,opened=false}
    function chest:SetAttribute(_,v) self.opened=v end
    local CFrame={new=function() return {} end}
    local Vector3={new=function() return pos end}
    local STAND_UP=2.5
    local function modelWorldPos(c) return c and c.Parent and c.pos end
    local function snapshotNearChest() metrics.snapshot=(metrics.snapshot or 0)+1 return {} end
    local prompt={}
    local function findChestPromptPreferred(c) return c and c.Parent and prompt end
    local function chestOpened(c) return c and c.opened end
    local function triggerPrompt(_,op)
        assert(operationValid(op))
        metrics.prompts+=1
        chest.opened=true
        return true
    end
    local function processNewSinceSnapshot(_,_,snapshot,_,op)
        assert(operationValid(op))
        metrics.polls+=1
        if not metrics.snapshotRef then metrics.snapshotRef=snapshot end
        assert(metrics.snapshotRef==snapshot, "Interrupted attempt lost its snapshot")
        task.wait(0.02)
        if metrics.interruptBatch then
            metrics.interruptBatch = false
            lp.Character.humanoid.Health=0
            lp.Character.humanoid.Died:Fire()
            return 1
        end
        return 0
    end
    local function processRaycastNewLoot() return 0 end
    __OPENING__
    local Tracked={chest}
    local CapturedList={}
    local function ensureHoverOn() end
    local function setSkipGuiVisible() end
    local function setChestRunToggleUI() end
    local function nextChestFromTracked() return Tracked[1] end
    local function removeTrackedChest() metrics.removed+=1 table.clear(Tracked) end
    local function teleportNearChest()
        assert(hrp(), "Teleported while dead")
        metrics.teleports+=1
        return true
    end
    local function teleportToCF() return teleportNearChest() end
    local function collectChestsSnapshot() return {chest} end
    local currentRunChest, runner
    local emptySince=0
    local attemptedAt={}
    local function clearTracked() table.clear(Tracked) end
    __STOPTRACKING__
    __SKIPPING__
    __RUNNER__
    local h={scheduler=scheduler,metrics=metrics,chest=chest,start=startRun,stop=stopRun,skip=skipActiveOrClosestChest,stopTracking=stopTracking}
    function h.die()
        lp.Character.humanoid.Health=0
        lp.Character.humanoid.Died:Fire()
    end
    function h.respawn()
        lp.CharacterRemoving:Fire(lp.Character)
        lp.Character=character()
        lp.CharacterAdded:Fire(lp.Character)
    end
    function h.setHealth(value) lp.Character.humanoid.Health=value end
    function h.reviveHealth()
        lp.Character.humanoid.state="Dead"
        lp.Character.humanoid.Health=100
        lp.Character.humanoid.HealthChanged:Fire(100)
    end
    function h.reviveState()
        lp.Character.humanoid.state="Running"
        lp.Character.humanoid.StateChanged:Fire("Dead","Running")
    end
    function h.startTracking() trackOn=true end
    function h.removing() lp.CharacterRemoving:Fire(lp.Character) end
    function h.pending() return pendingAttempt end
    function h.removeTracked() table.clear(Tracked) end
    function h.state() return runOn, runner end
    function h.token() return newOperation() end
    function h.valid(token) return operationValid(token) end
    function h.destroy() alive=false runEpoch+=1 end
    function h.evasion(value)
        C.State.EvasiveMovementActive=value
        C.State.EvasiveMovementEpoch=(C.State.EvasiveMovementEpoch or 0)+1
    end
    return h
end

do
    local h=newHarness()
    h.setHealth(0); h.start(); h.scheduler.runFor(1)
    assert(h.metrics.teleports==0 and h.metrics.prompts==0, "Retained dead HRP must not run")
    h.respawn(); h.scheduler.runFor(2)
    assert(h.metrics.removed==1, "Healthy respawn did not resume")
end

do
    local h=newHarness()
    h.start(); local old=h.token()
    h.scheduler.runFor(.1); h.die()
    h.scheduler.runFor(1)
    assert(h.metrics.prompts==0 and h.pending(), "Death in settle opened/forgot chest")
    h.respawn(); assert(not h.valid(old),"Old operation survived respawn")
    h.scheduler.runFor(2)
    assert(h.metrics.prompts==1 and h.metrics.removed==1)
end

do
    local h=newHarness()
    h.start(); h.scheduler.runFor(.35); h.die(); h.scheduler.runFor(1)
    assert(h.metrics.removed==0 and h.pending().opened, "Interrupted collection completed chest")
    local polls=h.metrics.polls
    h.scheduler.runFor(1); assert(h.metrics.polls==polls, "Collection continued while dead")
    h.removeTracked(); h.chest.Parent=nil -- Opening may remove/stream out model.
    h.respawn(); h.scheduler.runFor(2)
    assert(h.metrics.prompts==1 and h.metrics.snapshot==1 and h.metrics.removed==1,
        "Opened pending chest did not resume collection by saved position")
end

do
    local h=newHarness()
    h.start(); h.scheduler.runFor(.1); h.stop(); h.start()
    h.scheduler.runFor(2)
    assert(h.metrics.prompts==1 and h.metrics.removed==1, "Toggle restart duplicated worker")
end

do
    local h=newHarness()
    h.start(); h.scheduler.runFor(.35); h.stop(); h.scheduler.runFor(1)
    assert(h.metrics.removed==0 and h.pending())
    h.start(); h.scheduler.runFor(2)
    assert(h.metrics.prompts==1 and h.metrics.snapshot==1 and h.metrics.removed==1)
end

do
    local h=newHarness()
    h.start(); h.scheduler.runFor(.1); h.destroy(); h.scheduler.runFor(1)
    assert(h.metrics.prompts==0 and h.metrics.removed==0,"Destroy allowed stale work")
end
do
    local h=newHarness()
    h.start(); h.scheduler.runFor(.35)
    local old=h.token()
    h.die(); h.scheduler.runFor(.1)
    h.reviveHealth()
    assert(h.token()==nil, "Positive health while Dead state resumed too soon")
    h.reviveState()
    assert(h.token()~=nil and not h.valid(old), "Revival either stayed blocked or revived stale work")
    h.scheduler.runFor(2)
    assert(h.metrics.prompts==1 and h.metrics.removed==1, "Same-character revival lost pending collection")
end

do
    local h=newHarness()
    h.start(); h.scheduler.runFor(.1)
    local old=h.token()
    h.chest.Parent=nil
    assert(h.skip())
    assert(not h.pending() and not h.valid(old), "Skip retained pending work or old operation")
    h.scheduler.runFor(1)
    assert(h.metrics.prompts==0, "Skipped stale operation prompted the chest")
end

do
    local h=newHarness()
    h.start(); h.scheduler.runFor(.35)
    local pending=h.pending()
    local old=h.token()
    h.stopTracking()
    assert(h.pending()==pending and not h.valid(old), "Stop tracking lost collection or allowed stale work")
    h.scheduler.runFor(.2)
    h.startTracking(); h.start(); h.scheduler.runFor(2)
    assert(h.metrics.prompts==1 and h.metrics.removed==1, "Tracking restart failed to resume collection")
end

do
    local h=newHarness()
    h.start(); h.scheduler.runFor(.1); h.removing()
    h.reviveHealth(); h.reviveState()
    assert(h.token()==nil, "Removing character was revived by stale health/state events")
end
do
    local h=newHarness()
    h.metrics.interruptBatch=true
    h.start(); h.scheduler.runFor(.3)
    assert(h.pending() and h.pending().opened and h.metrics.removed==0,
        "Partial capture evidence lost when batch cancelled after collecting loot")
    h.chest.Parent=nil
    h.respawn(); h.scheduler.runFor(2)
    assert(h.metrics.prompts==1 and h.metrics.removed==1,
        "Interrupted confirmed collection retriggered instead of resuming by position")
end
do
    local h=newHarness()
    h.start(); h.scheduler.runFor(.1)
    h.evasion(true); h.scheduler.runFor(.5)
    assert(h.pending() and h.metrics.prompts==0, "Evasion did not pause pending chest")
    h.evasion(false); h.scheduler.runFor(2)
    assert(h.metrics.prompts==1 and h.metrics.removed==1, "Evasion release lost pending chest")
end
do
    local h=newHarness()
    h.start(); h.scheduler.runFor(.1)
    local op=h.token()
    h.evasion(true); h.evasion(false)
    assert(not h.valid(op), "Movement epoch failed to invalidate released old operation")
    h.scheduler.runFor(.15)
    assert(h.metrics.prompts==0 and h.pending(), "Old settle delay continued across evasive ownership")
    h.scheduler.runFor(2)
    assert(h.metrics.prompts==1 and h.metrics.removed==1)
end
print("PASS: 13 standalone recovery/arbitration scenarios against actual lifecycle, opening, runner, skip, and tracking source")
'''
template=template.replace('__LIFECYCLE__',lifecycle).replace('__CONSTANTS__',constants).replace('__OPENING__',opening).replace('__RUNNER__',runner).replace('__SKIPPING__',skipping).replace('__STOPTRACKING__',stoptracking)

capture=between('    local function captureInst(inst, op)', '    local function getCandidatesNear')
deep_template=r'''
local function newCaptureHarness()
    local scheduler = newScheduler()
    local task = scheduler.task
    local os = {clock=scheduler.clock}
    local alive = true
    local C = {State={}}
    local Enum = {HumanoidStateType={Dead="Dead"}}
    local function character()
        local ch={Parent=true,ChildAdded=newSignal(),root={Parent=true},hum={Health=100,Died=newSignal(),HealthChanged=newSignal(),StateChanged=newSignal(),state="Running"}}
        function ch.hum:GetState() return self.state end
        function ch:FindFirstChildOfClass() return self.hum end
        function ch:FindFirstChild() return self.root end
        return ch
    end
    local lp={Character=character(),CharacterAdded=newSignal(),CharacterRemoving=newSignal()}
    local function bind(c) return c end
    __LIFECYCLE__
    runOn=true trackOn=true
    local DragActive={}
    local CapturedSet={}
    local metrics={captured=0,stop=0}
    local function itemsFolder() return {} end
    local function isUnderItems() return true end
    local function isChestInst() return false end
    local function refreshDragRemotes() end
    local function dragStart(inst) DragActive[inst]={} return true end
    local function dragTrackRelease(inst) metrics.stop+=1 DragActive[inst]=nil end
    local function snapshotInst() return {} end
    local function setNoCollideAny() end
    local function setAnchoredAny() end
    local function addCaptured() metrics.captured+=1 end
    __CAPTURE__
    local h={scheduler=scheduler,metrics=metrics}
    function h.capture(inst)
        local op=newOperation()
        scheduler.task.spawn(function() captureInst(inst, op) end)
    end
    function h.die()
        lp.Character.hum.Health=0
        lp.Character.hum.Died:Fire()
    end
    function h.respawnAndAcquire(inst)
        lp.Character=character()
        lp.CharacterAdded:Fire(lp.Character)
        DragActive[inst]={}
    end
    return h
end
do
    local h=newCaptureHarness()
    local item={Parent=true}
    h.capture(item); h.scheduler.runFor(.03); h.die(); h.scheduler.runFor(.1)
    assert(h.metrics.captured==0 and h.metrics.stop==1,"Capture continued after death")
end
do
    local h=newCaptureHarness()
    local item={Parent=true}
    h.capture(item); h.scheduler.runFor(.03); h.die(); h.respawnAndAcquire(item); h.scheduler.runFor(.1)
    assert(h.metrics.captured==0 and h.metrics.stop==0,"Stale capture released new drag ownership")
end
print("PASS: 2 standalone capture cancellation scenarios")
'''
deep_template=deep_template.replace('__LIFECYCLE__',lifecycle).replace('__CAPTURE__',capture)

hover = between('    local hoverConn = nil', '    local function ensureHoverOn')
hover_template = r'''
do
    local vec
    vec=setmetatable({}, {__add=function() return vec end, __mul=function() return vec end})
    local Vector3={new=function() return vec end}
    local root={Position=vec,CFrame={LookVector=vec,RightVector=vec}}
    local function hrp() return root end
    local items={Parent=true}
    local function itemsFolder() return items end
    local item={Parent={},Anchored=false,underItems=false}
    local CapturedList={item}
    local CapturedSet={[item]=true}
    local CapturedSnaps={[item]={}}
    local HOLD_OFFSET_Y,HOLD_FORWARD=10,1.5
    local starts,stops=0,0
    local function isUnderItems(m) return m.underItems end
    local function dragStart() starts+=1 return true end
    local function dragTrackRelease() stops+=1 end
    local function setAnchoredAny(m,value) m.Anchored=value end
    local function setNoCollideAny() end
    __HOVER__
    hoverFollow()
    assert(starts==0 and stops==1 and not item.Anchored and #CapturedList==0,
        "Item moved to inventory was reacquired or retained after revival")
end
print("PASS: standalone hover drops items no longer under the world item folder")
'''
hover_template = hover_template.replace('__HOVER__', hover)
luau = os.environ.get("LUAU", "luau")
with tempfile.TemporaryDirectory(prefix=".chest-run-tests-", dir=test_dir) as temporary:
    test_path = Path(temporary) / "recovery.luau"
    test_path.write_text(scheduler + "\n" + template + "\n" + deep_template + "\n" + hover_template)
    subprocess.run([luau, str(test_path)], check=True)


