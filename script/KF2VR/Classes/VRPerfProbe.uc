// Test-build frame profiler for the local VR hand/weapon script paths.
// Actor.Clock reads zero in the shipped game, so scopes use the millisecond
// system clock: one scope rounds to whole milliseconds, but the sum over a
// window of hundreds of scopes is an unbiased estimate. Logged every
// ReportSeconds as KF2VR_PERF lines. Script only: it
// cannot see engine work (animation/skinning/render-thread) outside our calls.
// [KF2VR.VRPerfProbe] bDisabled=true in KFGame.ini turns it off.
class VRPerfProbe extends Object config(Game);

const NUM = 56;
const TICK = 0;
const NATIVEHANDS = 1;
const TICKPRE = 2;
const FOCUS = 3;
const INV = 4;
const INV_DROPS = 5;
const INV_PRE = 6;
const PLACEALL = 7;
const PLACEWEAPON = 8;
const PA_ARMS = 9;
const PA_TAIL = 10;
const INPUT = 11;
const IN_RELOADS = 12;
const IN_HANDS = 13;
const IN_SELECTORS = 14;
const IN_EARLY = 15;
const INV_RECOIL = 16;
const INV_COMBAT = 17;
const INV_TAIL = 18;
const HUD = 19;
const LATEPLACE = 20;
const PW_RENDER = 21;
const PW_MOTION = 22;
const PW_HANDS = 23;
const PW_FORCE = 24;
const PW_TAIL = 25;
const PW_LASER = 26;
const PW_LIGHT = 27;
const SESSION = 28;
const PRESENTER = 29;
const HANDFOV = 30;
const PA_FREE = 31;
const HUD_RENDER = 32;
// 33-39 are reserved for probes in code outside origin/main.
const TEXT_T = 33;
const BODYSLOTS = 34;
const IN_BRANCH = 35;
const LATESKIP = 36;
const HUD_READ = 40;
const HUD_WATCH = 41;
const HUD_READOUTS = 42;
const HUD_POUCHKEY = 43;
const HUD_POUCH = 44;
const HUD_PANELS = 45;
const HUD_SOURCE = 46;
const HUD_MARKERS = 47;
const TAIL_SELECT = 48;
const TAIL_RELOAD = 49;
const TAIL_OTHER = 50;
const LATE_EARLY = 51;

var config bool bDisabled;
// A/B switch for the bound-hand SetFOV(0) that ran on every placement.
var config bool bLegacyHandFOV;
// A/B switch: restores the post-recoil PlaceAll and every native late pass.
var config bool bLegacyPlacement;
var float ReportSeconds;

// Accumulators live in class defaults so static B/E need no object lookup.
// They are config only because UnrealScript lets static code write config
// defaults; nothing ever saves this class.
var string Names[NUM];
var config float Start[NUM];
var config int Depth[NUM];
var config float FrameMs[NUM];
var config int FrameCalls[NUM];
var config float SumMs[NUM];
var config float MaxMs[NUM];
var config int Calls[NUM];
var config int Frames, Discarded, HeldFrames[2], Reports;
var config float SumDelta, WindowStart;
var config string HeldName[2];
var config bool bRunning;

static final function B(int Id)
{
    local float T;
    if (!default.bRunning) return;
    default.Depth[Id] = default.Depth[Id] + 1;
    if (default.Depth[Id] > 1) return;
    T = WallMs();
    default.Start[Id] = T;
}

static final function float WallMs()
{
    local int Y, Mo, DW, D, H, Mi, S, Ms;
    class'WorldInfo'.static.GetWorldInfo().GetSystemTime(Y, Mo, DW, D, H, Mi, S, Ms);
    return float(((H * 60 + Mi) * 60 + S) * 1000 + Ms);
}

static final function E(int Id)
{
    local float T;
    if (!default.bRunning || default.Depth[Id] <= 0) return;
    default.Depth[Id] = default.Depth[Id] - 1;
    if (default.Depth[Id] > 0) return;
    T = WallMs() - default.Start[Id];
    // Midnight wraps the day clock: drop that one sample.
    if (T < 0 || T > 500) { default.Discarded = default.Discarded + 1; return; }
    default.FrameMs[Id] = default.FrameMs[Id] + T;
    default.FrameCalls[Id] = default.FrameCalls[Id] + 1;
}

// Called once per game frame from the local root bridge's Tick, before any probe.
static final function Frame(WorldInfo WI, float Delta, Object LeftItem, Object RightItem)
{
    local int I;
    local float Now;
    if (default.bDisabled) { default.bRunning = false; return; }
    default.bRunning = true;
    for (I = 0; I < NUM; ++I)
    {
        if (default.FrameCalls[I] > 0)
        {
            default.SumMs[I] = default.SumMs[I] + default.FrameMs[I];
            if (default.FrameMs[I] > default.MaxMs[I]) default.MaxMs[I] = default.FrameMs[I];
            default.Calls[I] = default.Calls[I] + default.FrameCalls[I];
        }
        default.FrameMs[I] = 0; default.FrameCalls[I] = 0; default.Depth[I] = 0;
    }
    default.Frames = default.Frames + 1;
    default.SumDelta = default.SumDelta + Delta;
    if (LeftItem != None) { default.HeldFrames[0] = default.HeldFrames[0] + 1; default.HeldName[0] = string(LeftItem.Class.Name); }
    if (RightItem != None) { default.HeldFrames[1] = default.HeldFrames[1] + 1; default.HeldName[1] = string(RightItem.Class.Name); }
    Now = WI.RealTimeSeconds;
    if (default.WindowStart <= 0 || Now < default.WindowStart) { ResetWindow(Now); return; }
    if (Now - default.WindowStart >= FMax(default.ReportSeconds, 0.5)) Report(WI, Now);
}

static final function ResetWindow(float Now)
{
    local int I;
    for (I = 0; I < NUM; ++I) { default.SumMs[I] = 0; default.MaxMs[I] = 0; default.Calls[I] = 0; }
    default.Frames = 0; default.SumDelta = 0; default.Discarded = 0;
    default.HeldFrames[0] = 0; default.HeldFrames[1] = 0;
    default.HeldName[0] = "none"; default.HeldName[1] = "none";
    default.WindowStart = Now;
}

static final function Report(WorldInfo WI, float Now)
{
    local int I, N, F;
    local float T, X;
    local string L, R;
    F = default.Frames;
    if (F <= 0) { ResetWindow(Now); return; }
    L = default.HeldFrames[0] * 2 > F ? default.HeldName[0] : "none";
    R = default.HeldFrames[1] * 2 > F ? default.HeldName[1] : "none";
    `log("KF2VR_PERF window frames=" $ F @ "seconds=" $ (Now - default.WindowStart)
        @ "avg_dt_ms=" $ (default.SumDelta * 1000 / F) @ "held_left=" $ L @ "held_right=" $ R
        @ "held_frames=" $ default.HeldFrames[0] $ "/" $ default.HeldFrames[1]
        @ "discarded=" $ default.Discarded @ "legacyHandFOV=" $ default.bLegacyHandFOV
        @ "legacyPlacement=" $ default.bLegacyPlacement);
    if (default.Reports < 3)
    {
        default.Reports = default.Reports + 1;
        // Calibration: a fixed script loop must read as a small nonzero time.
        T = WallMs();
        for (N = 0; N < 20000; ++N) X += N;
        T = WallMs() - T;
        `log("KF2VR_PERF sanity loop20k_ms=" $ T @ "tick_ms_total=" $ default.SumMs[TICK]
            @ "window_ms=" $ ((Now - default.WindowStart) * 1000) @ "clock=" $ (T > 0 ? "ok" : "zero") @ "x=" $ X);
    }
    for (I = 0; I < NUM; ++I)
    {
        if (default.Calls[I] <= 0) continue;
        `log("KF2VR_PERF name=" $ default.Names[I] @ "ms_per_frame=" $ (default.SumMs[I] / F)
            @ "max=" $ default.MaxMs[I] @ "calls_per_frame=" $ (float(default.Calls[I]) / F));
    }
    ResetWindow(Now);
}

defaultproperties
{
    ReportSeconds=2.0
    Names(0)="Tick"
    Names(1)="NativeHandsUpdate"
    Names(2)="TickPre"
    Names(3)="FocusFreeHands"
    Names(4)="Inventory.Update"
    Names(5)="Inv.Drops"
    Names(6)="Inv.Pre"
    Names(7)="PlaceAll"
    Names(8)="Presenter.PlaceWeapon"
    Names(9)="PlaceAll.ArmsSkel"
    Names(10)="PlaceAll.Tail"
    Names(11)="Input.Update"
    Names(12)="Input.Reloads"
    Names(13)="Input.UpdateHand"
    Names(14)="Input.Selectors"
    Names(15)="Input.Early"
    Names(16)="Inv.RecoilBody"
    Names(17)="Inv.Combat"
    Names(18)="Inv.Tail"
    Names(19)="SpatialHUD"
    Names(20)="LatePlacement"
    Names(21)="PW.Render"
    Names(22)="PW.Motion"
    Names(23)="PW.HandsLoop"
    Names(24)="PW.ForceUpdate"
    Names(25)="PW.Tail"
    Names(26)="PW.Laser"
    Names(27)="PW.Light"
    Names(28)="SessionUI"
    Names(29)="Presenter.Extra"
    Names(30)="PW.HandFOV"
    Names(31)="PlaceAll.FreeHands"
    Names(32)="HUDPanel.Render"
    Names(33)="VRText.T"
    Names(34)="BodySlots"
    Names(35)="Input.BranchMarks"
    Names(36)="LateSkipped"
    Names(37)="Spare37"
    Names(38)="Spare38"
    Names(39)="Spare39"
    Names(40)="HUD.Read"
    Names(41)="HUD.Watch"
    Names(42)="HUD.Readouts"
    Names(43)="HUD.PouchKey"
    Names(44)="HUD.PouchCounter"
    Names(45)="HUD.Panels"
    Names(46)="HUD.Source"
    Names(47)="HUD.Markers"
    Names(48)="Tail.Selectors"
    Names(49)="Tail.ReloadVisuals"
    Names(50)="Tail.Other"
    Names(51)="HUD.EarlyLateSkipped"
    Names(52)="Spare52"
    Names(53)="Spare53"
    Names(54)="Spare54"
    Names(55)="Spare55"
}
