// Physical input becomes explicit hand/item commands here. Inventory ownership
// is committed by VRHandInventory, so this layer can later submit the same
// requests to an authority without making controller side an item identity.
// X/A tap reloads; a double tap selects a physical secondary reload on supported
// guns. Hold modifies fire. Y/B selects or quick-swaps inventory,
// or toggles the head lamp when pressed beside the head.
class VRDualHandInput extends Object;

// UE3 stores bools as packed fields and rejects a direct fixed bool array.
struct VRDualHandState
{
    var bool bSelectorOpen;
    var bool bGripWasDown, bTriggerWasDown, bPhysicalTriggerWasDown;
    var bool bLowerWasDown, bUpperWasDown, bStickWasDown;
    var bool bLowerArmed, bUpperArmed, bStickArmed;
    var bool bUpperGesture, bUpperUsed, bUpperTapPending, bUpperDoubleTap, bLowerConsumed;
    var bool bParrying, bReloadPulse, bSelectorInitAttempted;
    var bool bSelectorTriggerArmed;
    var bool bSelectorConfirmPending;
    var bool bAxisArmed, bVerticalArmed, bSecondaryAction;
    // R20: this support hand fired the gun's secondary from its own trigger
    // grip; that mode stops when this trigger is released.
    var VRWeaponRuntime SupportFireRuntime;
    var int SupportFireMode;
    // A mode hold belongs to one uninterrupted physical press on this actor.
    var bool bModeTriggerReleased;
    var VRWeaponRuntime ModeHoldRuntime;
    var int ModeHoldOwnership, ModeHoldCalibration, ModeHoldRoomSpace;
    // Secondary-fed guns defer the primary tap until a second reload tap
    // can select their independent slot-one reload instead.
    var VRWeaponRuntime ReloadTapRuntime;
    var KFWeapon ReloadTapWeapon;
    var int ReloadTapOwnership, ReloadTapCalibration, ReloadTapRoomSpace;
    var float ReloadTapDeadline;
    var bool bReloadSecondPress;
    // A deliberate Deadbolt reload tap during shot recovery survives the
    // normal one-frame stock pulse, tied to this exact actor and ownership.
    var KFWeapon AuthoredReloadWeapon;
    var int AuthoredReloadOwnership;
    var float AuthoredReloadDeadline;
    var VRWeaponRuntime StockReloadRuntime;
    var KFWeapon StockReloadWeapon, StockReloadFinishedWeapon;
    var int StockReloadOwnership, StockReloadRequest, StockReloadSession, StockReloadCalibration;
    var float StockReloadDeadline;
    var bool bStockReloadStarted, bStockReloadInteractive;
};

var VRHandInventory Inventory;
var VRHandsBridge Bridge;
var VRHandSelector Selectors[2];
var VRDualHandState InputState[2];
var string SelectionMessage[2];
var KFWeapon LastWeapon[2];
var float UpperTime[2], LowerTime[2], UpperTapDeadline[2];
var float LastInputTime;
var VRWeaponRuntime CarryReleaseRuntime[2];
var float CarryReleaseDeadline[2];
var int CarryReleaseRevision[2], CarryReleaseCalibration[2], CarryReleaseRoom[2];
var int FireMode[2], PreviousToolButtons[2];
var bool bInitialized;
var bool bInteracting;
var int InteractHands;
var int InputSample;
var bool bSprintRequested;
var bool bSelectionClickWasDown, bSelectionArmed, bSelectionGesture, bSelectionUsed;
var float SelectionTime;
var VRPhysicalCrouch PhysicalCrouch;
var VRChestGrenade Grenade;
var VRTomahawks Tomahawks;
var VRTeleportLocomotion Teleport;
var VRSyringePouch Pouch;
var VRDoshWallet Wallet;
const DOSH_TOSS_SPEED = 400.0; // hand-aimed wheel toss before VRDoshThrow assistance (~800 uu/s out)
var VRDeployableHold Deployables;
var VRBrawlerBlast Brawler;
var VRDoorWelding Welding;
var VRInteractiveReload Reloads;
var VRCompoundBowInput Bow;
var VRArcFenceInput ArcFence;
var int NativeFocusRequested;
var float SprintResumeTime;
var float NextFireDiagTime[2];
// Two guns in hand: the magazine gestures (VRHandsBridge.bFlickEject etc.).
var vector LastBore[2];
var float LastBoreTime[2], EjectCooldownUntil[2], FlickEjectSpeed, EjectCooldown;
var byte bPouchSwapArmed[2];
// Strike drops: each gun root's and palm's last place, whether this gun was
// already in contact with the other, and a chest knock under judgement.
var vector LastGunRoot[2], LastStrikePalm[2];
var float LastStrikeTime[2], GunSpeed[2], PalmSpeed[2], ChestStrikeTime[2];
var byte bGunContact[2], bAtChest[2];
// Knock feedback: a queued haptic pattern, a spark at the knock, an outline
// of the chest zone to aim at (CHEST_BARS thin bars: CHEST_ARC along each
// curved edge and the two upright sides) and a small blinking dot under a
// revolver's muzzle (MuzzleCap, an EngineMeshes.Sphere; SphereHalfSize is its
// radius at scale 1), which is what the other hand knocks.
const CHEST_ARC = 6;
const CHEST_BARS = 14;
// The dot: DOT_BACK UU behind the muzzle, DOT_DROP UU below the barrel's
// bottom (MuzzleCapRadius), DOT_RADIUS UU across; all at the gun's scale.
const DOT_BACK = 1.5;
const DOT_DROP = 1.8;
const DOT_RADIUS = 0.6;
var float PatternAt[16], PatternStrength[16], PatternLength[16];
var byte PatternMask[16];
var StaticMeshComponent ChestBar[CHEST_BARS], MuzzleCap[2];
var MaterialInstanceConstant ChestMarkMaterial, MuzzleCapMaterial[2];
var float ChestFlashAt, MuzzleFlashAt[2], ChestBarThickness, CubeHalfSize, SphereHalfSize, PeakSpeed[2], PeakAt[2];
var float LastNear[2], ClosePeak[2], ClosePeakAt[2], ContactSince[2];
// KnockRackLatch: a chest knock leaves the gun on the chest, which must not
// rack the slide (VRBodyReloadAction). KnockSeatHold: nor may the new load
// seat at once (VRCylinderSession).
var float ChestEntrySpeed[2], KnockDwell;
var byte bChestFired[2], KnockRackLatch[2], KnockSeatHold[2];
// The chest zone: part of an upright cylinder round the body's vertical axis,
// ChestRadius across, its front ChestFront ahead of the body pivot at the
// chest's height (VRBodyReloadAction.ChestCentre), ChestHalfArc along the
// curve and ChestHalfHeight up and down each way from its centre (both times
// the placed size); a point as far as ChestInside behind the surface is
// still on it. One zone for both guns.
var float ChestRadius, ChestFront, ChestHalfArc, ChestHalfHeight, ChestInside;
// Chest knock entry, per hand: the zone-frame position of the grip root, the
// middle, the muzzle and the palm at the last sample (ChestPointLocal[Hand * 4
// + point]), the fastest approach INTO the surface over the last 0.15 s and
// the speed along it at that moment, kept at entry. A knock drives the gun
// back into the chest; a gun swept across it slides along. The knock is
// judged again through ChestJudgeWindow after entry while the gun stays on
// the surface, taking the best inward peak seen.
var vector ChestPointLocal[8];
var float ChestSampleAt[2], ChestInPeak[2], ChestInPeakAt[2], ChestSlideAtPeak[2], ChestEntrySlide[2];
var float ChestSlideRatio, ChestJudgeWindow, ChestSpeedScale, ChestApproach, ChestPeakHold;
// Two guns knocked in the same frame: the second reload's magazine removal
// was refused (magazine-removal-unavailable) and that gun lost its magazine
// for the whole reload. 30 ms apart both started cleanly, so a reload
// dispatched within DispatchSpacing of the other hand's waits that long.
var float DispatchSpacing;
var float LastDispatchAt[2], QueuedDispatchAt[2];
var VRWeaponRuntime QueuedDispatch[2];
// CHEST ZONE placement (as HOLSTER FIT): the zone's front centre rides the
// placing hand's palm, up and down and forward and back; the sticks size it;
// the trigger saves. ChestPlaceShift is the shift from the default place.
var bool ChestPlacing;
var int ChestPlaceHand;
var float ChestPlaceScale;
var vector ChestPlaceShift;
var byte bChestPlaceTriggerUp[2], bChestPlaceCancelUp[2];
// The slide rack at either hip (VRBodyReloadAction contact 4): an upright
// face on the outer thigh, HipOffset its right-hand centre in the body frame
// (the left one mirrored), HipHalfWidth along it and HipHalfHeight up and
// down; HipInside behind it still counts. Never drawn.
var float HipHalfWidth, HipHalfHeight, HipInside;
var vector HipOffset;
// The right thigh's vertical centre line in the body frame (X, Y; the left
// one mirrored). Each hip face looks away from it, horizontally, through
// the face's centre.
var vector ThighAxis;
// Zed grab: a squeeze made a moment before the palm reaches the Zed still
// takes it, if the hand closes in slowly enough not to be a punch.
var float LateGrabUntil[2], LateGrabWindow, LateGrabMaxSpeed;
var vector LateGrabPalm[2];
var float LateGrabPalmTime[2];
// Raw turn-stick deflection that counts as the outer rim for a jump.
const JumpRimMagnitude = 0.95;
// Forty degrees to either side of up owns jump, including the approach to
// the rim. Use the same boundary for turn exclusion and jump admission.
const JumpUpSlope = 0.839100;

// A tap waits briefly before it swaps, so a second tap can deliberately open
// the hand instead of swapping once and then immediately stowing the result.
const UPPER_HOLD_SECONDS = 0.25;
const UPPER_DOUBLE_TAP_SECONDS = 0.24;
const RELOAD_DOUBLE_TAP_SECONDS = 0.25;

// Sprint is latched: a click starts it in any stick direction and it lasts
// until the movement stick returns to centre. Firing, stock reloading, drawing
// and the other actions pause it; accepted physical reloads keep locomotion.
function CancelSprint()
{
    if (Bridge != None) SprintResumeTime = Bridge.WorldInfo.RealTimeSeconds + 0.35;
    if (Bridge != None && Bridge.PC != None) Bridge.PC.bRun = 0;
    if (Inventory != None && Inventory.ContextValid()) Inventory.SetSprinting(false);
}

// Ends the request outright: context loss, teleport and calibration.
function EndSprint()
{
    bSprintRequested = false;
    CancelSprint();
}

// Anything that stops this hand being a free fist: a thrown or pocketed item.
function bool HandCarrying(int Hand)
{
    return (Grenade != None && Grenade.IsHeld(Hand)) || (Wallet != None && Wallet.IsBusy(Hand))
        || (Reloads != None && Reloads.Recovery != None && Reloads.Recovery.OwnsHand(Hand))
        || (Bow != None && Bow.OwnsHand(Hand));
}

// A hand beside the head, not in front of the face, so a pistol raised to the
// eye never counts. Y/B pressed here is the head lamp, for any weapon; an
// empty hand can also squeeze its grip here without taking another item.
function bool HandAtTemple(int Hand)
{
    local vector Offset, X, Y, Z;
    local rotator Facing;
    if ((Bridge.NativeValidMask & (1 << Hand)) == 0 || Bridge.NativeHeadTracked == 0) return false;
    Offset = Bridge.PalmPosition(Hand) - Bridge.HeadPosition;
    Facing = Bridge.PC.Rotation; Facing.Pitch = 0; Facing.Roll = 0;
    GetAxes(Facing, X, Y, Z);
    return VSize(Offset) <= 20 && (Offset dot X) < 8 && Abs(Offset dot Y) >= 5;
}

function bool QuickSwapHand(int Hand)
{
    local bool Accepted;
    local VRWeaponRuntime CurrentPrimary, OtherPrimary;
    local KFWeapon Target;
    if (Hand < 0 || Hand > 1 || !ContextValid()) return false;
    Target = Inventory.PreviousItem[Hand];
    CurrentPrimary = Inventory.Registry.GetPrimary(Hand);
    // An open hand is the fallback quick-switch target. This also covers a
    // just-redrawn weapon whose exact prior state was open: its history names
    // itself until another weapon replaces it. Keep a distinct remembered
    // weapon as the higher-priority A/B quick-swap path below.
    if (Target == None || (CurrentPrimary != None && CurrentPrimary.Item == Target))
    {
        if (CurrentPrimary == None && Inventory.Registry.GetSupport(Hand) == None
            && !Inventory.HasGauntletHand(Hand))
        {
            ModeFeedback(Hand, false);
            return false;
        }
        Accepted = Inventory.ReleaseHand(Hand);
        ModeFeedback(Hand, Accepted);
        if (Accepted) { CancelSprint(); RefreshWeapon(Hand); }
        return Accepted;
    }
    OtherPrimary = Inventory.Registry.GetPrimary(1 - Hand);
    if (OtherPrimary != None && OtherPrimary.Item == Target)
    {
        ModeFeedback(Hand, false);
        return false;
    }
    if (!Inventory.Registry.IsOwned(Target) || !Inventory.CanDraw(Target))
    {
        ModeFeedback(Hand, false);
        return false;
    }
    Accepted = Inventory.Draw(Hand, Target, false, 0, true);
    ModeFeedback(Hand, Accepted);
    if (Accepted) { CancelSprint(); RefreshWeapon(Hand); }
    return Accepted;
}

// Double tapping Y/B always reaches a free hand, even when its remembered
// item is drawable. The normal release path owns history, stow state, poses
// and charged-fist rearming, so this does not manufacture inventory state.
// A hand that is already open draws the syringe instead.
function bool OpenHand(int Hand)
{
    local bool Accepted;
    if (Hand < 0 || Hand > 1 || !ContextValid()) return false;
    if (Inventory.OpenGauntletOffhand(Hand))
    {
        ModeFeedback(Hand, true);
        return true;
    }
    if (Inventory.Registry.GetPrimary(Hand) == None && Inventory.Registry.GetSupport(Hand) == None)
        return DrawSyringe(Hand);
    Accepted = Inventory.ReleaseHand(Hand);
    ModeFeedback(Hand, Accepted);
    if (Accepted) { CancelSprint(); RefreshWeapon(Hand); }
    return Accepted;
}

// Quick heal: Y/B tap then press-and-hold draws the syringe into that hand
// from any state. The replaced item becomes the hand's previous item, so a
// single tap afterwards returns it.
function bool DrawSyringe(int Hand)
{
    local bool Accepted;
    local KFWeapon W, Syringe;
    if (Hand < 0 || Hand > 1 || !ContextValid()) return false;
    foreach Bridge.Human.InvManager.InventoryActors(class'KFWeapon', W)
        if (Syringe == None && W.IsA('KFWeap_Healer_Syringe') && Inventory.Registry.IsOwned(W)) Syringe = W;
    // Drawn by button, it latches like a quick swap until the next squeeze.
    Accepted = Syringe != None && Inventory.CanDraw(Syringe) && Inventory.Draw(Hand, Syringe, false, 0, true);
    ModeFeedback(Hand, Accepted);
    if (Accepted) { CancelSprint(); RefreshWeapon(Hand); }
    return Accepted;
}

// The turn-stick click opens the movement hand's latched wheel.
function OpenSelector(int Hand)
{
    if ((Bridge.NativeValidMask & (1 << Hand)) == 0 || Inventory.HasWorldGrab(Hand)
        || (Reloads != None && Reloads.OwnsHand(Hand))) return;
    InputState[Hand].bUpperTapPending = false;
    Inventory.CancelTransfer();
    StopWeapon(Hand);
    Bridge.Hands[Hand].bTriggerArmed = false;
    InputState[Hand].bSelectorOpen = true;
    InputState[Hand].bSelectorTriggerArmed = false;
    InputState[Hand].bSelectorConfirmPending = false;
    InputState[Hand].bSelectorInitAttempted = false;
    EnsureSelectors();
    if (Selectors[Hand] != None) Selectors[Hand].OpenSelection();
    Bridge.NativeSelectorCapture = Bridge.NativeSelectorCapture | (1 << Hand);
    NativeFocusRequested = 1;
    ModeFeedback(Hand, true);
}

function CloseSelector(int Hand)
{
    InputState[Hand].bSelectorOpen = false;
    InputState[Hand].bSelectorTriggerArmed = false;
    InputState[Hand].bSelectorConfirmPending = false;
    Bridge.Hands[Hand].bTriggerArmed = false;
}

// A real trigger edge reports existing fire gates, at most twice per second.
function LogBlockedTrigger(int Hand, VRWeaponRuntime R, KFWeapon W, bool bEdge)
{
    local bool bReady, bArmed, bReload, bState;
    if (!bEdge || W == None || W.bDeleteMe || W.IsA('KFWeap_MeleeBase')
        || Bridge.WorldInfo.RealTimeSeconds < NextFireDiagTime[Hand]) return;
    bReady = R != None && R.Presenter != None && R.Presenter.bCalibrated && R.Presenter.NativeWeaponReady != 0;
    bArmed = Bridge.Hands[Hand].bTriggerArmed;
    bReload = Reloads != None && Reloads.BlocksFire(W);
    bState = W.IsInState('Active') || W.IsInState('WeaponFiring') || W.IsInState('WeaponSingleFiring')
        || W.IsInState('WeaponBurstFiring') || W.IsInState('Reloading');
    if (bReady && bArmed && !bReload && bState && W.AmmoCount[0] > 0) return;
    NextFireDiagTime[Hand] = Bridge.WorldInfo.RealTimeSeconds + 0.5;
    `log("KF2VR_FIRE_BLOCKED hand=" $ Hand @ "weapon=" $ W.Class @ "state=" $ W.GetStateName()
        @ "ammo=" $ W.AmmoCount[0] @ "primary=" $ (R != None)
        @ "calibrated=" $ (R != None && R.Presenter != None && R.Presenter.bCalibrated)
        @ "ready=" $ ((R != None && R.Presenter != None) ? R.Presenter.NativeWeaponReady : -1)
        @ "armed=" $ bArmed @ "reload_blocks=" $ bReload
        @ "hip=" $ (Reloads != None && Reloads.DualCylinderOwns(W))
        @ "break=" $ (Reloads != None && Reloads.BreakAction != None && Reloads.BreakAction.Gun == W)
        @ "pump=" $ (Reloads != None && Reloads.Pump != None && Reloads.Pump.Gun == W)
        @ "reload_active=" $ (Reloads != None && Reloads.bActive && Reloads.Gun == W));
}

function bool IsSelectorOpen(int Hand)
{
    return Hand >= 0 && Hand < 2 && InputState[Hand].bSelectorOpen;
}

// A cleared native latch after tracking loss is not itself a release. The
// bounds also reject NaN, infinities and negative/unavailable analog samples.
function bool ToggleGripForHand(int Hand)
{
    if (Inventory.Registry.GetSupport(Hand) != None) return !Bridge.bHoldSupportGrip;
    return Bridge.bToggleGrip;
}

function bool GripReleased(int Hand)
{
    local float Value;
    local int Bit;
    if (Bridge == None || Hand < 0 || Hand > 1) return false;
    Bit = 1 << Hand;
    Value = Hand == 0 ? Bridge.LeftGripValue : Bridge.RightGripValue;
    return (Bridge.NativeValidMask & Bridge.NativeGripActiveMask & Bit) != 0
        && (Bridge.NativeGripMask & Bit) == 0
        && Value == Value && Value >= 0 && Value <= 0.2;
}

function bool TriggerReleased(int Hand)
{
    local float Value;
    local int Bit;
    if (Bridge == None || Hand < 0 || Hand > 1) return false;
    Bit = 1 << Hand;
    Value = Hand == 0 ? Bridge.LeftTriggerValue : Bridge.RightTriggerValue;
    return (Bridge.NativeValidMask & Bridge.NativeTriggerActiveMask & Bit) != 0
        && (Bridge.NativeTriggerMask & Bit) == 0
        && Value == Value && Value >= 0 && Value <= 0.1;
}

function ClearModeHold(int Hand)
{
    InputState[Hand].ModeHoldRuntime = None;
}

function bool Initialize(VRHandInventory OwnerInventory)
{
    if (bInitialized || OwnerInventory == None || OwnerInventory.Bridge == None) return false;
    Inventory = OwnerInventory;
    Bridge = OwnerInventory.Bridge;
    FireMode[0] = -1;
    FireMode[1] = -1;
    LastInputTime = Bridge.WorldInfo.RealTimeSeconds;
    PhysicalCrouch = new(self) class'VRPhysicalCrouch';
    Bridge.CalibrationPanel = new(Bridge) class'VRCalibrationPanel';
    Bridge.CalibrationPanel.Bridge = Bridge;
    Grenade = new(self) class'VRChestGrenade';
    Grenade.Initialize(self);
    Tomahawks = new(self) class'VRTomahawks';
    Tomahawks.Initialize(self);
    Bridge.ValidateTeleportPreferences();
    Teleport = new(self) class'VRTeleportLocomotion';
    Teleport.Initialize(self);
    // The forearm syringe pouch and the hip dosh wallet are withdrawn from
    // play (post-playtest 2026-09-25): the syringe stays on the wheel and dosh
    // on the stock drop. Both classes stay in source; Pouch and Wallet remain
    // None, and every use below is guarded.
    Deployables = new(self) class'VRDeployableHold';
    Deployables.Initialize(self);
    Brawler = new(self) class'VRBrawlerBlast';
    Brawler.Initialize(self);
    Welding = new(self) class'VRDoorWelding';
    Welding.Initialize(self);
    Reloads = new(self) class'VRInteractiveReload';
    Reloads.Initialize(self);
    Bow = new(self) class'VRCompoundBowInput';
    Bow.Initialize(self);
    bInitialized = true;
    return true;
}

function bool ContextValid()
{
    return bInitialized && Inventory != None && Inventory.Registry != None
        && Bridge != None && !Bridge.bDeleteMe && Bridge.PC != None && Bridge.Human != None
        && Bridge.PC.Pawn == Bridge.Human && Bridge.Human.Health > 0
        && Bridge.NativeConnection > 0 && Bridge.NativeMenuActive == 0
        && Bridge.IsLocalVRContext()
        && Bridge.PC.UsingFirstPersonCamera()
        && (Bridge.PC.MyGFxManager == None
            || (!Bridge.PC.MyGFxManager.bMenusActive && !Bridge.PC.MyGFxManager.bMenusOpen
                && Bridge.PC.MyGFxManager.CurrentPopup == None));
}

// R20: a gun with a second trigger grip (the FAMAS shotgun grip, not its pump
// fore-end) fires its secondary from the support hand's own trigger, through
// the same gates as the lower-button secondary route. Returns true while this
// hand is supporting such a gun, which owns the hand's trigger.
// The gun whose shotgun trigger grip this hand holds: as the support of a
// rifle-grip primary, or (R20, Kvasir94 10-29) as the aiming primary itself when
// no hand is on the rifle grip.
function VRWeaponRuntime ShotgunGripRuntime(int Hand)
{
    local VRWeaponRuntime R;
    R = Inventory.Registry.GetSupport(Hand);
    if (R == None || R.PrimaryHand < 0 || R.PrimaryHand == Hand || R.Presenter == None
        || R.Presenter.PumpSupportHeld())
    {
        R = Inventory.Registry.GetPrimary(Hand);
        if (R == None || R.Presenter == None || !R.Presenter.ShotgunGripHeld()) return None;
    }
    if (!R.IsCurrent() || R.Item == None || R.AlternateKind() < 2
        || !class'VRSecondaryReloadCatalog'.static.SupportTriggerFires(R.Item.Class))
        return None;
    return R;
}

// An empty underbarrel (M203 and family) follows R7 like any physical feed
// (#218): with EMPTY TRIGGER RELOADS on the press is that feed's X/A request,
// the double tap on the gun hand; off, it clicks. Stock would turn it into its
// alt reload, which the physical secondary holds.
function bool EmptySecondaryTrigger(VRWeaponRuntime R, KFWeapon W, int Mode)
{
    if (Reloads == None || Reloads.Secondary == None || !Reloads.Enabled() || R == None || W == None
        || !class'VRSecondaryReloadCatalog'.static.Supported(W) || Mode != 1
        || W.HasAmmo(1) || !W.HasSpareAmmo(1) || R.PrimaryHand < 0 || R.PrimaryHand > 1) return false;
    Reloads.PlayDryFire(W, 1);
    if (Reloads.EmptyTriggerReloads() && !Reloads.TryAutomaticReload(R, R.PrimaryHand, true)
        && !Reloads.Secondary.TryBegin(R, R.PrimaryHand)) Reloads.Pulse(1 << R.PrimaryHand, 0.08, 0.01);
    return true;
}

function bool SupportTriggerFire(int Hand, bool Trigger, bool TriggerEdge)
{
    local VRWeaponRuntime R;
    local KFWeapon W;
    local int Mode;
    if (InputState[Hand].SupportFireRuntime != None && (!Trigger
        || InputState[Hand].SupportFireRuntime != ShotgunGripRuntime(Hand)))
    {
        if (InputState[Hand].SupportFireRuntime.Item != None)
            InputState[Hand].SupportFireRuntime.Item.StopFire(byte(InputState[Hand].SupportFireMode));
        InputState[Hand].SupportFireRuntime = None;
    }
    R = ShotgunGripRuntime(Hand);
    if (R == None) return false;
    if (!Trigger) Bridge.Hands[Hand].bTriggerArmed = true;
    if (!TriggerEdge || !Bridge.Hands[Hand].bTriggerArmed
        || (!Bridge.Hands[Hand].bGrip && R.PrimaryHand != Hand)
        || InputState[Hand].SupportFireRuntime != None) return true;
    Bridge.Hands[Hand].bTriggerArmed = false;
    W = R.Item;
    Mode = R.SecondaryFireMode();
    CancelSprint();
    if (Reloads != None && Reloads.BlocksFire(W, true)) { Reloads.Pulse(1 << Hand, 0.08, 0.01); return true; }
    if (Reloads != None && Reloads.AutomaticButtonRequired(W) && Reloads.DryFireInstead(W, Mode)) return true;
    if (EmptySecondaryTrigger(R, W, Mode)) return true;
    if (VRTrackedWeapon(W) != None) return true;
    R.StartAction(byte(Mode));
    InputState[Hand].SupportFireRuntime = R;
    InputState[Hand].SupportFireMode = Mode;
    return true;
}

function StopWeapon(int Hand)
{
    local KFWeapon W;
    local VRWeaponRuntime R;
    ClearModeHold(Hand);
    InputState[Hand].bModeTriggerReleased = false;
    if (Bow != None) Bow.CancelHand(Hand);
    ClearReloadTap(Hand);
    ClearStockPairedReload(Hand, true);
    InputState[Hand].AuthoredReloadWeapon = None;
    InputState[Hand].AuthoredReloadDeadline = 0;
    W = LastWeapon[Hand];
    if (W != None && !W.bDeleteMe && Inventory != None && Inventory.Registry != None
        && Inventory.Registry.IsOwned(W))
    {
        R = Inventory.Registry.FindItem(W);
        if (R != None) Inventory.StopItem(R, R.CarryPrimaryHand >= 0 && R.PrimaryHand < 0);
        else
        {
            if (VRTrackedWeapon(W) != None) VRTrackedWeapon(W).CancelTrackedInput();
            W.StopFire(0);
            W.StopFire(1);
            W.StopFire(2);
            W.StopFire(class'KFWeapon'.const.BASH_FIREMODE);
            if (W.IsA('KFWeap_MeleeBase')) W.StopFire(5);
        }
    }
    if (Deployables != None) Deployables.Cancel(Hand, true);
    FireMode[Hand] = -1;
    InputState[Hand].bSecondaryAction = false;
    InputState[Hand].bTriggerWasDown = false;
    InputState[Hand].bParrying = false;
    InputState[Hand].bReloadPulse = false;
    PreviousToolButtons[Hand] = 0;
    if (Bridge != None) Bridge.Hands[Hand].bTrigger = false;
}

// An enabled body rig and the chest grenade both hang off the torso, and both
// sets of offsets are configurable, so their zones can overlap: the default
// front slot sits about nine units from the default grenade anchor. Give a
// fresh grip to whichever anchor is nearer instead of fixing an order, which
// would let a re-tuned rig silently shadow the grenade or the reverse. A
// grenade zone that cannot currently retrieve never wins. Returns true when
// the body rig consumed the grip; VRBodySlots.Grip consumes its own refusals.
// A hand reaching into the syringe pouch, dosh pocket, chest grenade or a body
// slot means that item, even with a Zed clinching the player: a Clot's body
// sits inside the grab radius exactly when the syringe matters most. Geometry
// only, so an empty pouch still answers with its own refusal instead of
// falling through to a grab the player did not reach for.
// The squeeze came first and the palm arrives within LateGrabWindow, slower
// than a punch starts (VRPhysicalFist.StartSpeed): keep trying the grab.
function bool LateGrab(int Hand, bool Grip)
{
    local vector Palm;
    local float Now, Speed;
    Now = Bridge.WorldInfo.RealTimeSeconds;
    Palm = Bridge.PalmPosition(Hand);
    Speed = 0;
    if (LateGrabPalmTime[Hand] > 0 && Now > LateGrabPalmTime[Hand])
        Speed = VSize(Palm - LateGrabPalm[Hand]) / (Now - LateGrabPalmTime[Hand]);
    LateGrabPalm[Hand] = Palm; LateGrabPalmTime[Hand] = Now;
    return Grip && Now <= LateGrabUntil[Hand] && Speed <= LateGrabMaxSpeed
        && !HandCarrying(Hand) && !Inventory.HasGauntletHand(Hand);
}

function bool InBodyZone(int Hand)
{
    local vector P;
    P = Bridge.PalmPosition(Hand);
    if (Pouch != None && Pouch.Eligible(Hand)
        && VSize(P - Pouch.PouchPosition()) <= Pouch.GrabRadius()) return true;
    if (Wallet != None && VSize(P - Wallet.PocketPosition(Hand)) <= Wallet.PocketRadius) return true;
    if (Grenade != None && Grenade.InGrabZone(Hand)) return true;
    return Inventory.BodySlots != None && Inventory.BodySlots.Hover[Hand] >= 0;
}

// AS2's grab choice: where the controller points outweighs how far the
// target is (weights 0.5 and 0.35 for items in reach), unless the hand is
// already on top of a candidate (AS2's 0.1-0.2 m; 7.5 UU here), when
// distance alone decides. Scores are comparable only between candidates
// that are each within their own reach.
function float GrabScore(int Hand, vector Target, float Reach)
{
    local vector Offset;
    local float Distance, Facing;
    Offset = Target - Bridge.PalmPosition(Hand);
    Distance = VSize(Offset);
    if (Distance <= 0.01) return 1.0;
    Facing = (Normal(Offset) dot vector(Hand == 0 ? Bridge.LeftRotation : Bridge.RightRotation) + 1) * 0.5;
    return 0.5 * Facing + 0.35 * FClamp(1 - Distance / FMax(Reach, 1), 0, 1);
}

// True when the hand should take A rather than B.
function bool PrefersTarget(int Hand, vector A, float ReachA, vector B, float ReachB)
{
    local float DA, DB;
    DA = VSize(Bridge.PalmPosition(Hand) - A);
    DB = VSize(Bridge.PalmPosition(Hand) - B);
    if (DA <= 7.5 || DB <= 7.5) return DA <= DB;
    return GrabScore(Hand, A, ReachA) >= GrabScore(Hand, B, ReachB);
}

// The support-side sidearm holster shares its hip with the dosh pocket and
// the ammo pouch. The hovered holster takes the squeeze when the AS2-style
// choice above prefers it over the other target.
function bool BodySlotNearer(int Hand, vector Other, optional float OtherReach)
{
    local VRBodySlots Slots;
    Slots = Inventory != None ? Inventory.BodySlots : None;
    if (Slots == None || Hand < 0 || Hand > 1 || Slots.Hover[Hand] < 0) return false;
    if (OtherReach <= 0) OtherReach = Slots.SlotRadius;
    return PrefersTarget(Hand, Slots.Positions[Slots.Hover[Hand]], Slots.SlotRadius, Other, OtherReach);
}

// Reload reach may overlap a configured body contact. Compare only contacts
// that the hand actually reaches, using the same AS2 choice as body holsters.
function bool BodyContactPreferred(int Hand, vector Other, float OtherReach)
{
    local vector P;
    P = Bridge.PalmPosition(Hand);
    if (BodySlotNearer(Hand, Other, OtherReach)) return true;
    if (Pouch != None && Pouch.Eligible(Hand)
        && VSize(P - Pouch.PouchPosition()) <= Pouch.GrabRadius()
        && PrefersTarget(Hand, Pouch.PouchPosition(), Pouch.GrabRadius(), Other, OtherReach)) return true;
    if (Wallet != None && VSize(P - Wallet.PocketPosition(Hand)) <= Wallet.PocketRadius
        && PrefersTarget(Hand, Wallet.PocketPosition(Hand), Wallet.PocketRadius, Other, OtherReach)) return true;
    return Grenade != None && Grenade.Retrievable(Hand) && Grenade.InGrabZone(Hand)
        && PrefersTarget(Hand, Grenade.SlotGrabPosition(), Grenade.ChestGrabRadius(), Other, OtherReach);
}

// The ammo pouch sits at the hip, where a gun held low brings its fore-end.
// A free hand nearer the held gun's support grip than the pouch regrips the
// gun instead of taking ammo (#123). Every pouch grab arbitrates through here.
function bool PouchContactPreferred(int Hand, vector PouchAt, float Reach)
{
    local VRWeaponRuntime R;
    local vector Zone;
    local quat ZoneRotation;
    if (BodyContactPreferred(Hand, PouchAt, Reach)) return true;
    if (Inventory == None || Inventory.Registry == None || Hand < 0 || Hand > 1
        || Inventory.Registry.GetSupport(Hand) != None) return false;
    R = Inventory.Registry.GetPrimary(1 - Hand);
    return R != None && R.IsCurrent() && R.Presenter != None && Inventory.SupportGrabContact(R, Hand)
        && R.Presenter.GetSupportGripWorld(R.Item, Zone, ZoneRotation)
        && PrefersTarget(Hand, Zone, 18, PouchAt, Reach);
}

function bool TryBodyAnchor(int Hand)
{
    local VRBodySlots Slots;
    local int Slot;
    Slots = Inventory != None ? Inventory.BodySlots : None;
    if (Slots == None || Hand < 0 || Hand > 1) return false;
    Slot = Slots.Hover[Hand];
    if (Slot < 0 || Slot >= 5) return false;
    if (Grenade != None && Grenade.Retrievable(Hand)
        && PrefersTarget(Hand, Grenade.SlotGrabPosition(), Grenade.ChestGrabRadius(),
            Slots.Positions[Slot], Slots.SlotRadius)) return false;
    return Slots.Grip(Hand);
}

function CancelHand(int Hand)
{
    local int I;
    local VRWeaponRuntime R;
    if (Brawler != None) Brawler.Cancel(Hand);
    if (Inventory != None && Inventory.Registry != None)
        for (I = 0; I < Inventory.Registry.Items.Length; ++I)
        {
            R = Inventory.Registry.Items[I];
            if (R == None) continue;
            R.bCarrySawRelease = false; R.bCarryReleaseArmed = false; R.bCarrySupportReleaseArmed = false;
        }
    // Lost tracking or context cancels a world hold; the next grab needs a
    // real released sample before its edge can arm again.
    if (Inventory != None) Inventory.ReleaseWorldGrab(Hand, true);
    if (Grenade != None) Grenade.CancelHand(Hand);
    if (Tomahawks != None) Tomahawks.CancelHand(Hand);
    if (Wallet != None) Wallet.CancelHand(Hand);
    if (Pouch != None) Pouch.Forget(Hand);
    if (Reloads != None) Reloads.CancelHand(Hand);
    StopWeapon(Hand);
    if (Inventory != None) Inventory.CancelTransfer();
    InputState[Hand].bSelectorOpen = false;
    InputState[Hand].bSelectorTriggerArmed = false;
    InputState[Hand].bSelectorConfirmPending = false;
    SelectionMessage[Hand] = "";
    InputState[Hand].bLowerArmed = false;
    InputState[Hand].bUpperArmed = false;
    InputState[Hand].bStickArmed = false;
    InputState[Hand].bAxisArmed = false;
    InputState[Hand].bVerticalArmed = false;
    InputState[Hand].bUpperGesture = false;
    InputState[Hand].bUpperUsed = false;
    InputState[Hand].bUpperTapPending = false;
    InputState[Hand].bUpperDoubleTap = false;
    InputState[Hand].bLowerConsumed = true;
    InputState[Hand].bGripWasDown = false;
    InputState[Hand].bPhysicalTriggerWasDown = false;
    InputState[Hand].bLowerWasDown = false;
    InputState[Hand].bUpperWasDown = false;
    InputState[Hand].bStickWasDown = false;
    UpperTime[Hand] = 0;
    UpperTapDeadline[Hand] = 0;
    LowerTime[Hand] = 0;
    if (Bridge != None)
    {
        Bridge.Hands[Hand].bGripArmed = false;
        Bridge.Hands[Hand].bTriggerArmed = false;
    }
    if (Selectors[Hand] != None) Selectors[Hand].HideSelector();
}

// A menu or lost tracking cancels actions and disarms edges, but it does not
// manufacture a physical release. Hold-grip items stow after a valid released
// sample returns; toggle-grip items stay owned until a deliberate new press.
function Cancel()
{
    if (Bridge != None && Bridge.CalibrationPanel != None)
        Bridge.CalibrationPanel.CancelBaselineCapture();
    if (Inventory != None && Inventory.LocalDrops != None) Inventory.LocalDrops.ResetIntent();
    if (ArcFence != None) ArcFence.Cancel();
    if (bInteracting && Bridge != None && Bridge.PC != None && KFPlayerInput(Bridge.PC.PlayerInput) != None)
        Bridge.WorldInfo.TimerHelper.ClearTimer('InteractTimer', Bridge.PC.PlayerInput);
    bInteracting = false;
    InteractHands = 0;
    HideKnockMarks();
    CancelHand(0);
    CancelHand(1);
    EndSprint();
    if (Welding != None) Welding.Cancel();
    NativeFocusRequested = 0;
    if (Teleport != None) Teleport.CancelTransaction();
    if (PhysicalCrouch != None) PhysicalCrouch.Cancel(Bridge);
    // Context loss returns before the equipment helpers' next update. Hide
    // their presentation here so an old tracked pose cannot remain in view.
    if (Pouch != None && Pouch.PocketMesh != None) Pouch.PocketMesh.SetHidden(true);
    if (Wallet != None && Wallet.PocketMesh != None) Wallet.PocketMesh.SetHidden(true);
    if (Grenade != None) Grenade.ReleaseZoneMarker();
    bSelectionArmed = false; bSelectionGesture = false; bSelectionClickWasDown = false;
    if (Bridge != None)
    {
        Bridge.NativeMoveX = 0; Bridge.NativeMoveY = 0; Bridge.NativeTurnX = 0;
        Bridge.NativeSelectorCapture = 0;
        if (Bridge.PC != None && Bridge.PC.PlayerInput != None) Bridge.PC.bRun = 0;
    }
}

// Preserve a short release/reach button window without leaving the old hand
// bound, firing, or able to redirect input to a different weapon.
function NoteCarryRelease(VRWeaponRuntime R, int Hand)
{
    CarryReleaseRuntime[Hand] = R;
    CarryReleaseDeadline[Hand] = Bridge.WorldInfo.RealTimeSeconds + 0.5;
    CarryReleaseRevision[Hand] = R.OwnershipRevision;
    CarryReleaseCalibration[Hand] = Bridge.NativeCalibrationEpoch;
    CarryReleaseRoom[Hand] = Bridge.NativeRoomSpaceEpoch;
}

function TryCarryReleaseButton(int Hand, bool Lower)
{
    local VRWeaponRuntime R;
    R = CarryReleaseRuntime[Hand];
    if (R == None) return;
    if (!R.IsCurrent() || R.PrimaryHand >= 0 || R.SupportHand != 1-Hand
        || Inventory.GetHeldForHand(1-Hand) != R || Inventory.GetHeldForHand(Hand) != None
        || R.OwnershipRevision != CarryReleaseRevision[Hand]
        || Bridge.NativeCalibrationEpoch != CarryReleaseCalibration[Hand]
        || Bridge.NativeRoomSpaceEpoch != CarryReleaseRoom[Hand]
        || Bridge.WorldInfo.RealTimeSeconds > CarryReleaseDeadline[Hand])
    { CarryReleaseRuntime[Hand] = None; return; }
    if (!Lower || InputState[Hand].bLowerWasDown || !InputState[Hand].bLowerArmed
        || InputState[Hand].bSelectorOpen || HandCarrying(Hand) || Reloads == None) return;
    CarryReleaseRuntime[Hand] = None;
    InputState[Hand].bLowerConsumed = true;
    if (!Reloads.bActive && R.CanEjectEmptyMagazine(Bridge.bAllowFullMagazineEject
        || R.CanStartReload() || R.Item.AmmoCount[0] < R.Item.MagazineCapacity[0]))
        Reloads.Begin(R, R.SupportHand, true);
}

function DisarmDrawInputs(int Hand)
{
    // A draw and a new squeeze may share one sample. Consume that squeeze so
    // UpdateHand cannot immediately toggle the just-drawn weapon back off.
    ClearModeHold(Hand);
    InputState[Hand].bModeTriggerReleased = false;
    InputState[Hand].bGripWasDown = (Bridge.NativeGripMask & (1 << Hand)) != 0;
    if (InputState[Hand].bGripWasDown) Bridge.Hands[Hand].bGripArmed = false;
    Bridge.Hands[Hand].bTriggerArmed = false;
    InputState[Hand].bUpperArmed = false;
    InputState[Hand].bLowerArmed = false;
    InputState[Hand].bLowerConsumed = true;
}

function RefreshWeapon(int Hand)
{
    local VRWeaponRuntime R;
    local KFWeapon W;
    R = Inventory.Registry.GetPrimary(Hand);
    if (R != None && R.IsCurrent()) W = R.Item;
    if (LastWeapon[Hand] == W) return;
    StopWeapon(Hand);
    LastWeapon[Hand] = W;
    Bridge.Hands[Hand].bTriggerArmed = false;
    InputState[Hand].bLowerConsumed = true;
}

function Update(float DeltaTime)
{
    local int Hand;
    local float Now, InputDelta;
    if (Bridge == None) { Cancel(); return; }
    Now = Bridge.WorldInfo.RealTimeSeconds;
    InputDelta = FClamp(Now - LastInputTime, 0, 1);
    LastInputTime = Now;
    if (!ContextValid()) { Cancel(); return; }
    if (++InputSample == MaxInt) InputSample = 1;
    for (Hand = 0; Hand < 2; ++Hand)
        if (QueuedDispatch[Hand] != None && Now >= QueuedDispatchAt[Hand])
        {
            if (QueuedDispatch[Hand].Item != None && !QueuedDispatch[Hand].Item.bDeleteMe
                && QueuedDispatch[Hand].PrimaryHand == Hand)
                DispatchReload(QueuedDispatch[Hand], Hand);
            QueuedDispatch[Hand] = None;
        }
    UpdateSelection(InputDelta);
    NativeFocusRequested = int(IsSelectorOpen(0) || IsSelectorOpen(1));
    PhysicalCrouch.Update(Bridge, InputDelta);
    if (Inventory.LocalDrops != None) Inventory.LocalDrops.SampleMotion();
    UpdateSupportCarry();
    if (Bow != None) Bow.Update(InputDelta);
    Grenade.Update(InputDelta);
    if (Tomahawks != None) Tomahawks.Update(InputDelta);
    if (Wallet != None) Wallet.Update(InputDelta);
    Deployables.Update(InputDelta);
    // Ahead of the hands: a reload that takes the off hand this frame must own
    // it before UpdateHand reads its trigger as a use press.
    Reloads.Update(InputDelta);
    // A reload this update completed notifies the authority before the shots below.
    if (Reloads != None) Reloads.WatchReloadEnds();
    UpdateStockPairedReloads();
    if (Inventory.LocalDrops != None) Inventory.LocalDrops.UpdateCatch();
    if (ArcFence == None) ArcFence = new(self) class'VRArcFenceInput';
    ArcFence.Update(self, InputDelta);
    UpdateLocomotion(InputDelta);
    // Stick clicks belong to locomotion even while a reload, world grab or
    // pending drop owns the hand. Consume their edges before those paths can
    // return from UpdateHand, or a held click repeats every frame.
    for (Hand = 0; Hand < 2; ++Hand)
    {
        if ((Bridge.NativeValidMask & Bridge.NativeStickClickActiveMask & (1 << Hand)) == 0)
        {
            InputState[Hand].bStickWasDown = false;
            InputState[Hand].bStickArmed = false;
        }
        else
        {
            InputState[Hand].bStickWasDown = (Bridge.NativeStickClickMask & (1 << Hand)) != 0;
            if (!InputState[Hand].bStickWasDown) InputState[Hand].bStickArmed = true;
        }
    }
    // Selector gestures follow real time, including during KF2 Zed Time.
    for (Hand = 0; Hand < 2; ++Hand) UpdateHand(Hand, InputDelta);
    TickPatterns();
    UpdateChestPlacement(InputDelta);
    UpdateChestMarks();
    UpdateMuzzleMarks();
    UpdateEmptyInteraction();
    if (Pouch != None) Pouch.Update(InputDelta);
    Welding.Update(InputDelta);
    EnsureSelectors();
    PlaceSelectors();
    Bridge.CalibrationPanel.Update();
}

function UpdateSupportCarry()
{
    local int I, Hand, Bit;
    local VRWeaponRuntime R;
    local float Value;
    if (Inventory.WorldDrops != None && Inventory.WorldDrops.Busy()) return;
    for (I = 0; I < Inventory.Registry.Items.Length; ++I)
    {
        R = Inventory.Registry.Items[I];
        if (R == None) continue;
        if (R.CarryArmCalibration != Bridge.NativeCalibrationEpoch
            || (R.PrimaryHand >= 0 && IsSelectorOpen(R.PrimaryHand))
            || (R.PrimaryHand < 0 && R.SupportHand >= 0 && IsSelectorOpen(R.SupportHand))
            || (Bridge.NativeValidMask & Bridge.NativeGripActiveMask & 3) != 3)
        {
            R.bCarrySawRelease = false; R.bCarryReleaseArmed = false;
            R.bCarrySupportReleaseArmed = false; R.CarryArmPrimaryToken = 0;
        }
        R.CarryArmCalibration = Bridge.NativeCalibrationEpoch;
        if ((R.PrimaryHand >= 0 && IsSelectorOpen(R.PrimaryHand))
            || (R.PrimaryHand < 0 && R.SupportHand >= 0 && IsSelectorOpen(R.SupportHand))
            || (Bridge.NativeValidMask & Bridge.NativeGripActiveMask & 3) != 3) continue;
        if (R.CarryPrimaryHand >= 0 && R.PrimaryHand < 0 && R.SupportHand >= 0)
        {
            Hand = R.SupportHand;
            Value = Hand == 0 ? Bridge.LeftGripValue : Bridge.RightGripValue;
            if (Bridge.bHoldSupportGrip || ((Bridge.NativeGripMask & (1 << Hand)) != 0 && Value >= 0 && Value <= 1))
                R.bCarrySupportReleaseArmed = true;
            continue;
        }
        if (R.Item.Class==class'KFWeap_SMG_G18' && R.SupportHand>=0)
        {
            Hand=R.SupportHand; Value=Hand==0 ? Bridge.LeftGripValue : Bridge.RightGripValue;
            if (Bridge.bHoldSupportGrip || ((Bridge.NativeGripMask & (1<<Hand))!=0 && Value>=0.65 && Value<=1))
                R.bCarrySupportReleaseArmed=true;
        }
        // Items without a local drop (the syringe) still stow on Hold release.
        if (Inventory.LocalDrops == None || R.PrimaryHand < 0 || KFWeap_DualBase(R.Item) != None
            || (!Inventory.LocalDrops.Eligible(R) && Inventory.HasGauntletHand(R.PrimaryHand)))
        { R.bCarryReleaseArmed = false; R.CarryArmPrimaryToken = 0; continue; }
        // Hold is released by an open tracked hand, including normal draws.
        // Spawn equipment and quick swaps wait for their first squeeze.
        Hand = R.PrimaryHand; Bit = 1 << Hand;
        if (R.CarryArmPrimaryToken != Hand+1)
        { R.bCarryReleaseArmed = false; R.bCarrySawRelease = false; }
        R.CarryArmPrimaryToken = Hand+1;
        R.CarryArmRevision = R.OwnershipRevision;
        if (!Bridge.bToggleGrip && !Inventory.WaitsForFirstGrip(R, Hand))
            R.bCarryReleaseArmed = true;
        Value = Hand == 0 ? Bridge.LeftGripValue : Bridge.RightGripValue;
        if (GripReleased(Hand) && !R.bCarryReleaseArmed) R.bCarrySawRelease = true;
        // MIXED (#158): while a held support grip braces the gun, the trigger
        // hand's squeeze is already the hold, so opening it hands the gun to
        // the support hand without first needing a fresh toggle press.
        // The held grip bit is enough there: it is the squeeze already holding.
        if ((Bridge.NativeGripMask & Bit) != 0
            && ((Value >= 0.65 && Value <= 1 && (!Bridge.bToggleGrip || R.bCarrySawRelease))
                || (R.SupportHand >= 0 && Bridge.bHoldSupportGrip
                    && (Bridge.NativeGripMask & (1 << R.SupportHand)) != 0)))
            R.bCarryReleaseArmed = true;
        else if (GripReleased(Hand) && R.bCarryReleaseArmed)
        {
            if (R.Item.Class==class'KFWeap_SMG_G18' && !Bridge.bToggleGrip)
            {
                if (Inventory.ReleaseHand(Hand,true)) R.bCarryReleaseArmed=false;
            }
            else if (R.SupportHand >= 0 && (!Bridge.bHoldSupportGrip
                || (Bridge.NativeGripMask & (1 << R.SupportHand)) != 0))
            {
                if (Inventory.EnterSupportCarry(Hand)) R.bCarryReleaseArmed = false;
                else if (!R.bCarrySawRelease)
                {
                    // Once per refused hand-off: which gate held the gun.
                    R.bCarrySawRelease = true;
                    `log("KF2VR_SUPPORT_CARRY phase=refused weapon=" $ R.Item.Class.Name @ "hand=" $ Hand
                        @ "setting=" $ Bridge.bSupportHandCarry @ "available=" $ Bridge.SupportCarryAvailable()
                        @ "eligible=" $ Inventory.CarryEligible(R)
                        @ "tracking=" $ (R.Presenter != None && R.Presenter.HasValidSupportTracking())
                        @ "transfer=" $ Inventory.IsTransferPending(Hand));
                }
            }
            else if (!Bridge.bToggleGrip && (!Inventory.WorldDropsActive()
                    || !class'VRWorldDropGun'.static.HasWorldArt(R.Item))
                && Inventory.ReleaseHand(Hand, true)) R.bCarryReleaseArmed = false;
        }
    }
}

function UpdateLocomotion(float RealDelta)
{
    local int Hand, MoveHand, Bit;
    local float X, Y, Magnitude, Yaw, RawX;
    local vector Direction;
    local rotator Reference;
    local bool bTeleportMode, bRunNow, bSmoothTurn;
    local VRSessionUI Session;
    MoveHand = Clamp(Bridge.MovementHand, 0, 1);
    Session = Bridge.MenuSession();
    bSmoothTurn = Session != None && !Session.bSnapTurn;
    // Teleport replaces the walk, not the turn. The turn stick keeps working
    // throughout an aim, so a destination and an arrival facing stay separate
    // choices made with separate thumbs.
    bTeleportMode = Bridge.LocomotionMode == 1 && Teleport != None;
    // This caller stops updating the teleport helper in smooth mode, so clear
    // its transaction here rather than waiting for the helper's mode gate.
    if (!bTeleportMode && Teleport != None) Teleport.CancelTransaction();
    // Start neutral each frame. A turn-hand selector consumes its stick;
    // the movement stick can walk while its hand points at the wheel.
    Bridge.NativeMoveX = 0;
    Bridge.NativeMoveY = 0;
    Bridge.NativeTurnX = 0;
    for (Hand = 0; Hand < 2; ++Hand)
    {
        Bit = 1 << Hand;
        if ((IsSelectorOpen(Hand) && Hand != MoveHand) || ChestPlacing)
        {
            // Placing the chest zone, both sticks size it.
            // Releasing a latched selector with its stick still displaced
            // must not turn into a movement or turn edge.
            InputState[Hand].bAxisArmed = false;
            InputState[Hand].bVerticalArmed = false;
            continue;
        }
        X = Hand == 0 ? Bridge.LeftStickX : Bridge.RightStickX;
        Y = Hand == 0 ? Bridge.LeftStickY : Bridge.RightStickY;
        Magnitude = Sqrt(X*X + Y*Y);
        if ((Bridge.NativeValidMask & Bridge.NativeStickActiveMask & Bit) == 0
            || X != X || Y != Y || Abs(X) > 1 || Abs(Y) > 1)
        { InputState[Hand].bAxisArmed = false; InputState[Hand].bVerticalArmed = false; X = 0; Y = 0; Magnitude = 0; }
        else if (Magnitude <= 0.12)
        { InputState[Hand].bAxisArmed = true; InputState[Hand].bVerticalArmed = true; }
        RawX = X;
        if (!InputState[Hand].bAxisArmed || Magnitude <= 0.12) { X = 0; Y = 0; }
        else if (Magnitude > 1) { X /= Magnitude; Y /= Magnitude; }
        if (Hand == MoveHand)
        {
            // The teleport owner reads this stick itself, including the dead
            // zone and the release edge. Leaving the stock walk out of the
            // loop keeps one reader per stick in either mode.
            if (bTeleportMode) continue;
            Bridge.NativeMoveX = X; Bridge.NativeMoveY = Y;
            if (Bridge.bControllerRelativeMovement)
            {
                Reference = Hand == 0 ? Bridge.LeftRotation : Bridge.RightRotation;
                Yaw = float(NormalizeRotAxis(Reference.Yaw - Bridge.PC.Rotation.Yaw)) * Pi / 32768.0;
                Direction.X = Y * Cos(Yaw) - X * Sin(Yaw);
                Direction.Y = Y * Sin(Yaw) + X * Cos(Yaw);
                Bridge.NativeMoveX = Direction.Y; Bridge.NativeMoveY = Direction.X;
            }
            // Any direction starts and holds sprint; only centring the stick ends it.
            if (X*X + Y*Y <= 0.04) bSprintRequested = false;
            else if ((Bridge.NativeValidMask & Bridge.NativeStickClickActiveMask & Bridge.NativeStickClickMask & Bit) != 0
                && !InputState[Hand].bStickWasDown && InputState[Hand].bStickArmed)
            {
                // A sprint click also stands a button crouch up.
                bSprintRequested = true;
                PhysicalCrouch.StandUp(Bridge);
            }
        }
        else
        {
            Bridge.NativeTurnX = 0;
            if (InputState[Hand].bAxisArmed)
            {
                // The entire upward jump sector owns the approach and rim
                // push, so lateral thumb drift cannot also rotate the player.
                if (Y <= 0 || Abs(X) > Y * JumpUpSlope)
                {
                    if (bSmoothTurn)
                    {
                        // Full smooth turn outside the upward cone.
                        if (Abs(RawX) > 0.12) Bridge.NativeTurnX = RawX > 0 ? 1 : -1;
                    }
                    else if (Abs(X) > 0.12)
                        // Fade snap turn with vertical tilt; avoid a hard
                        // diagonal cutoff while the thumb wobbles.
                        Bridge.NativeTurnX = (X > 0 ? 1 : -1) * (Abs(X)-0.12)/0.88
                            * FClamp((Abs(X)/Magnitude - 0.3) / 0.4, 0, 1);
                }
                // Jump and crouch are deliberate pushes to the rim: the raw
                // deflection must reach JumpRimMagnitude, mostly vertical. 0.75
                // on Y alone made a relaxed thumb on the turn stick jump during
                // ordinary play. Down toggles a crouch for seated players; up
                // stands from it before it jumps.
                if (InputState[Hand].bVerticalArmed && Magnitude >= JumpRimMagnitude
                    && ((Y > 0 && Abs(X) <= Y * JumpUpSlope)
                        || (Y < 0 && Abs(Y) >= Magnitude * 0.85 && Abs(Y) > Abs(X))))
                {
                    if (Y < 0) { if (Bridge.bStickCrouch) PhysicalCrouch.ToggleButtonCrouch(Bridge); }
                    else if (PhysicalCrouch.bButtonCrouch) PhysicalCrouch.StandUp(Bridge);
                    else Bridge.PC.PlayerInput.Jump();
                    InputState[Hand].bVerticalArmed = false;
                }
            }
        }
    }
    // The turn click offers the welder at a door; elsewhere it toggles the
    // movement hand's wheel. The movement click still owns sprint/cancel.
    Hand = 1 - MoveHand;
    Bit = 1 << Hand;
    if ((Bridge.NativeValidMask & Bridge.NativeStickClickActiveMask & Bridge.NativeStickClickMask & Bit) != 0
        && !InputState[Hand].bStickWasDown && InputState[Hand].bStickArmed)
    {
        if (IsSelectorOpen(MoveHand)) CloseSelector(MoveHand);
        else if (!IsSelectorOpen(0) && !IsSelectorOpen(1))
        {
            if (Welding != None && Welding.WantsStickClick()) Welding.StickClick();
            else OpenSelector(MoveHand);
        }
    }
    if (bTeleportMode)
    {
        // VRTeleportLocomotion reads the movement stick directly. Do not let a
        // latched wheel on that hand preview, buffer or commit a teleport.
        if (IsSelectorOpen(MoveHand))
        {
            InputState[MoveHand].bAxisArmed = false;
            Teleport.CancelTransaction();
            return;
        }
        Teleport.Update(RealDelta);
        return;
    }
    if (Bridge.Human.bIsCrouched) bSprintRequested = false;
    // A busy weapon or a held trigger pauses the latched request; it resumes
    // on its own once both hands are free again.
    bRunNow = bSprintRequested && Bridge.WorldInfo.RealTimeSeconds >= SprintResumeTime;
    for (Hand = 0; Hand < 2; ++Hand)
    {
        if (Bridge.Hands[Hand].bTrigger && (Reloads == None || !Reloads.OwnsHand(Hand)))
        { bRunNow = false; SprintResumeTime = Bridge.WorldInfo.RealTimeSeconds + 0.35; }
        if (Inventory.Registry.GetPrimary(Hand) != None
            && !Inventory.ItemAllowsSprint(Inventory.Registry.GetPrimary(Hand))) bRunNow = false;
    }
    Bridge.PC.bRun = bRunNow ? 1 : 0;
    if (!bRunNow && Inventory != None && Inventory.ContextValid()) Inventory.SetSprinting(false);
}

function ModeFeedback(int Hand, bool Accepted)
{
    Bridge.QueueHandHaptic(1 << Hand, Accepted ? 0.25 : 0.08, Accepted ? 0.035 : 0.08);
}

// The stock item a hand would throw: what it holds, if stock lets it go
// (bCanThrow: not the knife, 9mm backup, welder, or a VR pair member).
function KFWeapon DroppableWeapon(int Hand)
{
    local VRWeaponRuntime R;
    R = Inventory.Registry.GetPrimary(Hand);
    if (Inventory.WorldDropsActive()) R = Inventory.GetHeldForHand(Hand);
    if (R == None || R.Item == None || R.Item.bDeleteMe || !R.IsCurrent()) return None;
    if (Inventory.WorldDropsActive()) return R.Item;
    if (class'VRWeaponPair'.static.ForMember(R.Item) != None || !R.Item.CanThrow()) return None;
    return R.Item;
}

// Throws the hand's item with stock ServerThrowOtherWeapon, which re-checks
// ownership and CanThrow on the authority and spawns the ordinary pickup a
// teammate can collect. Returns true to close the wheel.
function bool DropHeldWeapon(int Hand)
{
    local KFWeapon W;
    W = DroppableWeapon(Hand);
    if (W == None) { Inventory.Pulse(Hand); return false; }
    if (Inventory.WorldDropsActive()) return Inventory.WorldDrops.QueueMenuDrop(W, Hand);
    StopWeapon(Hand);
    Bridge.Hands[Hand].bTriggerArmed = false;
    Bridge.PC.ServerThrowOtherWeapon(W);
    return true;
}

function bool HasDosh()
{
    return Bridge.PC.PlayerReplicationInfo != None && Bridge.PC.PlayerReplicationInfo.Score >= 1;
}

// Wheel DROP > DROP DOSH: one stock toss (same amount, debit and pickup) from
// the wheel hand's palm, forward along that controller's aim.
function bool TossDosh(int Hand)
{
    local vector Position, Velocity;
    local bool Thrown;
    if (Hand < 0 || Hand > 1 || !ContextValid() || !HasDosh()) { Inventory.Pulse(Hand); return false; }
    Position = Bridge.PalmPosition(Hand);
    Velocity = vector(Bridge.Hands[Hand].AimRotation) * DOSH_TOSS_SPEED;
    Thrown = Bridge.RequestNetworkDosh(Position, Velocity);
    if (!Thrown) Thrown = class'VRDoshThrow'.static.Toss(Bridge, Bridge.Human, Position, Velocity, Bridge.HeadPosition);
    if (Thrown) ModeFeedback(Hand, true);
    else Inventory.Pulse(Hand);
    return Thrown;
}

function UpdateSelection(float DeltaTime)
{
    local int Hand, Bit, UpperBit;
    local bool Upper, Edge, HeldWheel;
    local float TriggerValue, Now;
    Bridge.NativeSelectorCapture = 0;
    for (Hand = 0; Hand < 2; ++Hand)
    {
        Bit = 1 << Hand;
        UpperBit = Hand == 0 ? 2 : 4;
        if ((Bridge.NativeValidMask & Bit) == 0 || (Bridge.NativePhysicalButtonActiveMask & UpperBit) == 0
            || Inventory.HasWorldGrab(Hand) || (Reloads != None && Reloads.OwnsHand(Hand)))
        {
            InputState[Hand].bSelectorOpen = false;
            InputState[Hand].bUpperArmed = false;
            InputState[Hand].bUpperGesture = false;
            InputState[Hand].bUpperUsed = false;
            InputState[Hand].bUpperTapPending = false;
            InputState[Hand].bUpperDoubleTap = false;
            InputState[Hand].bUpperWasDown = false;
            InputState[Hand].bSelectorTriggerArmed = false;
            InputState[Hand].bSelectorConfirmPending = false;
            UpperTime[Hand] = 0;
            UpperTapDeadline[Hand] = 0;
            continue;
        }
        Upper = (Bridge.NativePhysicalButtonMask & UpperBit) != 0;
        Edge = Upper && !InputState[Hand].bUpperWasDown && InputState[Hand].bUpperArmed;
        if (!Upper) InputState[Hand].bUpperArmed = true;
        Now = Bridge.WorldInfo.RealTimeSeconds;
        // A first tap is held only for the double-tap window. Resolve it
        // before reading a later press, which keeps a late second tap as a
        // fresh gesture rather than an accidental open hand.
        if (InputState[Hand].bUpperTapPending && Now >= UpperTapDeadline[Hand])
        {
            InputState[Hand].bUpperTapPending = false;
            QuickSwapHand(Hand);
            RefreshWeapon(Hand);
            Bridge.Hands[Hand].bTriggerArmed = false;
        }
        if (Edge && !IsSelectorOpen(Hand) && HandAtTemple(Hand))
        {
            // Head lamp: the press is spent here, so neither the release
            // quick-swap nor the hold wheel follows it.
            Bridge.Human.ToggleEquipment();
            ModeFeedback(Hand, true);
            InputState[Hand].bUpperGesture = true;
            InputState[Hand].bUpperUsed = true;
            InputState[Hand].bUpperTapPending = false;
            InputState[Hand].bUpperDoubleTap = false;
            UpperTime[Hand] = 0;
        }
        else if (Edge)
        {
            InputState[Hand].bUpperGesture = true;
            InputState[Hand].bUpperUsed = IsSelectorOpen(Hand);
            InputState[Hand].bUpperDoubleTap = InputState[Hand].bUpperTapPending;
            InputState[Hand].bUpperTapPending = false;
            if (InputState[Hand].bUpperUsed)
            {
                InputState[Hand].bSelectorOpen = false;
                InputState[Hand].bSelectorTriggerArmed = false;
                InputState[Hand].bSelectorConfirmPending = false;
                Bridge.Hands[Hand].bTriggerArmed = false;
            }
            UpperTime[Hand] = 0;
        }
        if (Upper && InputState[Hand].bUpperGesture && !InputState[Hand].bUpperUsed)
        {
            UpperTime[Hand] += DeltaTime;
            if (UpperTime[Hand] >= UPPER_HOLD_SECONDS && InputState[Hand].bUpperDoubleTap)
            {
                // Tap then hold: quick heal rather than a second way to the wheel.
                StopWeapon(Hand);
                Bridge.Hands[Hand].bTriggerArmed = false;
                DrawSyringe(Hand);
                InputState[Hand].bUpperUsed = true;
            }
            else if (UpperTime[Hand] >= UPPER_HOLD_SECONDS)
            {
                InputState[Hand].bUpperTapPending = false;
                Inventory.CancelTransfer();
                StopWeapon(Hand);
                Bridge.Hands[Hand].bTriggerArmed = false;
                InputState[Hand].bSelectorOpen = true;
                InputState[Hand].bSelectorTriggerArmed = false;
                InputState[Hand].bSelectorConfirmPending = false;
                InputState[Hand].bSelectorInitAttempted = false;
                EnsureSelectors();
                if (Selectors[Hand] != None) Selectors[Hand].OpenSelection();
                InputState[Hand].bUpperUsed = true;
            }
        }
        if (IsSelectorOpen(Hand) && Selectors[Hand] != None)
        {
            HeldWheel = Selectors[Hand].MenuPage == 0 && !Selectors[Hand].bUtilities;
            TriggerValue = HeldWheel ? (Hand == 0 ? Bridge.LeftGripValue : Bridge.RightGripValue)
                : (Hand == 0 ? Bridge.LeftTriggerValue : Bridge.RightTriggerValue);
            // Pointing moves the wheel cursor, so an armed squeeze holds it
            // before the pull itself can tip the controller to a neighbour.
            if (!InputState[Hand].bSelectorConfirmPending)
                Selectors[Hand].ReadSelection(InputState[Hand].bSelectorTriggerArmed && TriggerValue > 0.3);
            if (((HeldWheel ? Bridge.NativeGripActiveMask : Bridge.NativeTriggerActiveMask) & Bit) == 0 || TriggerValue != TriggerValue
                || TriggerValue < 0 || TriggerValue > 1)
            {
                InputState[Hand].bSelectorTriggerArmed = false;
                InputState[Hand].bSelectorConfirmPending = false;
            }
            else if (TriggerValue <= 0.1 && ((HeldWheel ? Bridge.NativeGripMask : Bridge.NativeTriggerMask) & Bit) == 0)
            {
                if (InputState[Hand].bSelectorConfirmPending)
                {
                    // A full click confirms the hovered tile. Freeze it during
                    // the squeeze, and consume the release before weapon input.
                    InputState[Hand].bSelectorConfirmPending = false;
                    InputState[Hand].bSelectorOpen = false;
                    if (!Selectors[Hand].CommitSelection()) InputState[Hand].bSelectorOpen = true;
                    else Selectors[Hand].BeginCollapse();
                    Bridge.Hands[Hand].bTriggerArmed = false;
                }
                InputState[Hand].bSelectorTriggerArmed = true;
            }
            else if (TriggerValue >= (HeldWheel ? 0.65 : 0.55) && InputState[Hand].bSelectorTriggerArmed)
            {
                InputState[Hand].bSelectorTriggerArmed = false;
                if (HeldWheel && (Bridge.NativeGripMask & Bit) != 0)
                {
                    // Continuous-held wheel acts as a pocket: this squeeze
                    // admits the draw now. Its later release is a real toss.
                    InputState[Hand].bSelectorConfirmPending = false;
                    InputState[Hand].bSelectorOpen = false;
                    if (!Selectors[Hand].CommitSelection()) InputState[Hand].bSelectorOpen = true;
                    else Selectors[Hand].BeginCollapse();
                    DisarmDrawInputs(Hand); // consume confirm before catches/support
                }
                else if (!HeldWheel) InputState[Hand].bSelectorConfirmPending = true;
            }
        }
        if (!Upper && InputState[Hand].bUpperWasDown && InputState[Hand].bUpperGesture)
        {
            // Holding opens a latched wheel; releasing frees the thumb for
            // locomotion. A first short tap waits for a second, while the
            // second short tap explicitly opens the hand.
            if (!InputState[Hand].bUpperUsed)
            {
                if (InputState[Hand].bUpperDoubleTap)
                {
                    OpenHand(Hand);
                    Bridge.Hands[Hand].bTriggerArmed = false;
                }
                else
                {
                    InputState[Hand].bUpperTapPending = true;
                    UpperTapDeadline[Hand] = Now + UPPER_DOUBLE_TAP_SECONDS;
                }
            }
            InputState[Hand].bUpperGesture = false;
            InputState[Hand].bUpperDoubleTap = false;
        }
        if (InputState[Hand].bUpperGesture || IsSelectorOpen(Hand)) Bridge.NativeSelectorCapture = 1;
        // The gesture state owns its edge history, including frames where
        // weapon/grip dispatch returns early for another interaction.
        InputState[Hand].bUpperWasDown = Upper;
    }
}

function UpdateHand(int Hand, float DeltaTime)
{
    local int Bit, LowerBit, UpperBit, Buttons, ActiveButtons;
    local bool Grip, Trigger, Lower, Upper, GripEdge, Reload, Melee, PhysicalMelee, EffectiveTrigger, WantParry;
    local bool HadSelector, TriggerEdge, OwnershipCommand;
    local bool Physical, bReloadWasRunning;
    local bool bTriggerReleased, bPreviousTriggerReleased;
    local KFWeapon W;
    local VRWeaponRuntime R;
    Bit = 1 << Hand;
    LowerBit = Hand == 0 ? 1 : 8; // X / A
    UpperBit = Hand == 0 ? 2 : 4; // Y / B
    RefreshWeapon(Hand);
    if (Inventory.WorldDrops != None && Inventory.WorldDrops.OwnsHand(Hand))
    {
        ClearModeHold(Hand);
        InputState[Hand].bModeTriggerReleased = false;
        InputState[Hand].bLowerArmed = false;
        ClearReloadTap(Hand);
        Grip = (Bridge.NativeGripMask & Bit) != 0;
        Bridge.Hands[Hand].bGrip = Grip;
        Bridge.Hands[Hand].bGripArmed = false;
        Bridge.Hands[Hand].bTriggerArmed = false;
        InputState[Hand].bGripWasDown = Grip;
        InputState[Hand].bLowerConsumed = true;
        return;
    }
    if ((Bridge.NativeValidMask & Bridge.NativeGripActiveMask & Bit) == 0)
    {
        CancelHand(Hand);
        return;
    }
    // Placing the chest zone owns both hands, as HOLSTER FIT does: the trigger
    // saves, Y / B cancels; held weapons neither fire nor drop meanwhile.
    if (ChestPlacing)
    {
        Grip = (Bridge.NativeGripMask & Bit) != 0;
        ChestPlacementInput(Hand, (Bridge.NativeTriggerMask & Bridge.NativeTriggerActiveMask & Bit) != 0,
            (Bridge.NativePhysicalButtonMask & Bridge.NativePhysicalButtonActiveMask & UpperBit) != 0);
        StopWeapon(Hand);
        Bridge.Hands[Hand].bTriggerArmed = false;
        Bridge.Hands[Hand].bGrip = Grip;
        InputState[Hand].bGripWasDown = Grip;
        InputState[Hand].bPhysicalTriggerWasDown = true;
        InputState[Hand].bLowerConsumed = true;
        InputState[Hand].bUpperArmed = false;
        return;
    }
    // A world grab is hand occupancy. While it holds, this hand runs nothing
    // else -- no weapon, selector, body slot or grenade path -- and the other
    // hand is unaffected. A world grab is hold-to-grab even under toggle grip.
    if (Inventory.HasWorldGrab(Hand))
    {
        Grip = (Bridge.NativeGripMask & Bit) != 0;
        if (!Grip)
        {
            Inventory.ReleaseWorldGrab(Hand);
            if (GripReleased(Hand)) Bridge.Hands[Hand].bGripArmed = true;
        }
        StopWeapon(Hand);
        Bridge.Hands[Hand].bTriggerArmed = false;
        Bridge.Hands[Hand].bGrip = Grip;
        InputState[Hand].bGripWasDown = Grip;
        InputState[Hand].bPhysicalTriggerWasDown = false;
        InputState[Hand].bLowerConsumed = true;
        return;
    }
    // Reload work owns the off hand the same way: its trigger is holding a
    // magazine or pinching the slide, never a use press or a draw.
    if (Reloads != None && Reloads.OwnsHand(Hand))
    {
        ClearModeHold(Hand);
        InputState[Hand].bModeTriggerReleased = false;
        InputState[Hand].bLowerArmed = false;
        ClearReloadTap(Hand);
        Grip = (Bridge.NativeGripMask & Bit) != 0;
        Bridge.Hands[Hand].bTriggerArmed = false;
        Bridge.Hands[Hand].bGrip = Grip;
        InputState[Hand].bGripWasDown = Grip;
        InputState[Hand].bPhysicalTriggerWasDown = true;
        InputState[Hand].bLowerConsumed = true;
        return;
    }
    Buttons = Bridge.NativePhysicalButtonMask;
    ActiveButtons = Bridge.NativePhysicalButtonActiveMask;
    Grip = (Bridge.NativeGripMask & Bit) != 0;
    Trigger = (Bridge.NativeTriggerMask & Bridge.NativeTriggerActiveMask & Bit) != 0;
    bTriggerReleased = TriggerReleased(Hand);
    bPreviousTriggerReleased = InputState[Hand].bModeTriggerReleased;
    InputState[Hand].bModeTriggerReleased = bTriggerReleased;
    TriggerEdge = Trigger && !InputState[Hand].bPhysicalTriggerWasDown;
    InputState[Hand].bPhysicalTriggerWasDown = Trigger;
    Lower = (Buttons & ActiveButtons & LowerBit) != 0;
    Upper = (Buttons & ActiveButtons & UpperBit) != 0;
    if (GripReleased(Hand))
        Bridge.Hands[Hand].bGripArmed = true;
    if ((Bridge.NativeTriggerActiveMask & Bit) == 0) Bridge.Hands[Hand].bTriggerArmed = false;
    else if (bTriggerReleased)
        Bridge.Hands[Hand].bTriggerArmed = true;
    if ((ActiveButtons & LowerBit) == 0)
    {
        ClearReloadTap(Hand);
        InputState[Hand].bLowerArmed = false;
        InputState[Hand].bLowerConsumed = true;
    }
    else if (!Lower) InputState[Hand].bLowerArmed = true;
    if ((ActiveButtons & UpperBit) == 0)
    {
        InputState[Hand].bUpperArmed = false;
        InputState[Hand].bUpperGesture = false;
    }
    else if (!Upper) InputState[Hand].bUpperArmed = true;

    if (!Lower || !InputState[Hand].bLowerArmed || !bTriggerReleased) ClearModeHold(Hand);

    HadSelector = InputState[Hand].bSelectorOpen;
    if (Lower && !InputState[Hand].bLowerWasDown && InputState[Hand].bLowerArmed)
    {
        LowerTime[Hand] = 0;
        InputState[Hand].bLowerConsumed = HadSelector;
    }
    TryCarryReleaseButton(Hand, Lower);
    if (Lower && InputState[Hand].bLowerWasDown) LowerTime[Hand] += DeltaTime;
    GripEdge = Grip && !InputState[Hand].bGripWasDown && Bridge.Hands[Hand].bGripArmed;
    if (ArcFence != None && ArcFence.Handle(self, Hand, Lower, TriggerEdge, GripEdge))
    {
        StopWeapon(Hand);
        InputState[Hand].bGripWasDown = Grip;
        InputState[Hand].bLowerWasDown = Lower;
        return;
    }
    // Returning to this carried gun's primary contact takes the fresh squeeze
    // before nearby headlamp, welder or world-grab acquisition zones.
    if (GripEdge && !HadSelector && Inventory.TryRegripCarry(Hand))
    { GripEdge = false; OwnershipCommand = true; }
    // The temple gesture owns only a fresh squeeze of a genuinely free hand.
    // Reload and world holds returned above; body contacts and transfers keep
    // their existing priority. Spend the edge until a real grip release.
    if (GripEdge && !HadSelector && Inventory.Registry.GetPrimary(Hand) == None
        && Inventory.Registry.GetSupport(Hand) == None && !Inventory.HasGauntletHand(Hand)
        && !Inventory.IsTransferPending(Hand) && !HandCarrying(Hand)
        && (Deployables == None || !Deployables.IsHeld(Hand))
        && !InBodyZone(Hand) && HandAtTemple(Hand))
    {
        Bridge.Human.ToggleEquipment();
        ModeFeedback(Hand, true);
        Bridge.Hands[Hand].bGripArmed = false;
        GripEdge = false;
    }
    // A free hand on the door's welder hologram takes the welder; the
    // hologram only shows near a weldable door, ahead of a nearby Zed grab.
    if (GripEdge && !HadSelector && Welding != None && !InBodyZone(Hand) && Welding.TryGrabHologram(Hand))
    {
        StopWeapon(Hand);
        Bridge.Hands[Hand].bGripArmed = false;
        Bridge.Hands[Hand].bTriggerArmed = false;
        GripEdge = false;
        OwnershipCommand = true;
    }
    // A fresh squeeze decides the world grab once, before the generic weapon,
    // body-slot and chest-grenade fallbacks below -- unless the hand is in one
    // of the player's own body zones, where the zone wins.
    if (GripEdge && !HadSelector && Inventory.Registry.GetPrimary(Hand) == None
        && Inventory.Registry.GetSupport(Hand) == None && !InBodyZone(Hand)
        && Bridge.ZedGrabAllowed() && !Inventory.HasGauntletHand(Hand))
        LateGrabUntil[Hand] = Bridge.WorldInfo.RealTimeSeconds + LateGrabWindow;
    if (!Grip) LateGrabUntil[Hand] = 0;
    if (((GripEdge && !HadSelector) || LateGrab(Hand, Grip)) && Inventory.Registry.GetPrimary(Hand) == None
        && Inventory.Registry.GetSupport(Hand) == None && !InBodyZone(Hand)
        && Inventory.TryWorldGrab(Hand))
    {
        LateGrabUntil[Hand] = 0;
        StopWeapon(Hand);
        Bridge.Hands[Hand].bGripArmed = false;
        Bridge.Hands[Hand].bTriggerArmed = false;
        Bridge.Hands[Hand].bGrip = true;
        InputState[Hand].bGripWasDown = true;
        InputState[Hand].bLowerWasDown = Lower;
        InputState[Hand].bLowerConsumed = true;
        return;
    }
    // Then a highlighted floor item: the squeeze becomes a gravity-pull lock
    // rather than a fist. It holds the hand like a world grab until released.
    if (GripEdge && !HadSelector && Inventory.Registry.GetPrimary(Hand) == None
        && Inventory.Registry.GetSupport(Hand) == None && !InBodyZone(Hand)
        && Inventory.TryGravityLock(Hand))
    {
        StopWeapon(Hand);
        Bridge.Hands[Hand].bGripArmed = false;
        Bridge.Hands[Hand].bTriggerArmed = false;
        Bridge.Hands[Hand].bGrip = true;
        InputState[Hand].bGripWasDown = true;
        InputState[Hand].bLowerWasDown = Lower;
        InputState[Hand].bLowerConsumed = true;
        return;
    }
    if (GripEdge && !HadSelector)
    {
        if (Inventory.Registry.GetSupport(Hand) != None && !Bridge.bHoldSupportGrip)
        {
            R = Inventory.Registry.GetSupport(Hand);
            if (R.PrimaryHand < 0 && Inventory.WorldDropsActive())
                Inventory.WorldDrops.QueueMenuDrop(R.Item, Hand);
            else Inventory.ReleaseHand(Hand, true);
            OwnershipCommand = true;
        }
        else
        {
            OwnershipCommand = true;
            // A squeeze on the other gun's slide or handle racks it; the
            // support contact still wins wherever the hand is nearer it.
            if (Reloads != None && Reloads.ClaimIdleRack(Hand)) {}
            // An authored support contact takes priority when the weapon is
            // close enough to overlap the chest grenade zone.
            else if (!Inventory.TryGrab(Hand)
                && (Wallet == None || BodySlotNearer(Hand, Wallet.PocketPosition(Hand), Wallet.PocketRadius) || !Wallet.TryGrab(Hand))
                && (Pouch == None || (Grenade != None && Grenade.PrefersOver(Hand, Pouch.PouchPosition())) || !Pouch.TryGrab(Hand))
                && !TryBodyAnchor(Hand)) Grenade.TryGrab(Hand);
        }
    }
    if (GripReleased(Hand) && !HadSelector && Inventory.Registry.GetSupport(Hand) != None
        && Bridge.bHoldSupportGrip)
    {
        R = Inventory.Registry.GetSupport(Hand);
        if ((R.Item.Class!=class'KFWeap_SMG_G18' && R.CarryPrimaryHand < 0) || R.bCarrySupportReleaseArmed)
        { Inventory.ReleaseHand(Hand, true); OwnershipCommand = true; }
    }
    Bridge.Hands[Hand].bGrip = Grip || Inventory.Registry.GetPrimary(Hand) != None;
    // Binding invalidates the affected pose. Publish both items again before
    // either hand can fire, including support acquired by the other hand.
    if (OwnershipCommand) Inventory.PlaceAll();
    RefreshWeapon(Hand);
    InputState[Hand].bGripWasDown = Grip;
    // A hand-to-hand transfer lasts only while the receiving hand squeezes at
    // the grip. Re-check it every frame: an empty receiver that lets go never
    // reaches ReleaseHand, and the stale candidate disarmed the gun hand's
    // trigger for good (#145, a squeeze near a pistol slide after the rack).
    if (Inventory.IsTransferPending(Hand) && Inventory.ValidateTransferCandidate())
    {
        StopWeapon(Hand);
        Bridge.Hands[Hand].bTriggerArmed = false;
        InputState[Hand].bLowerConsumed = true;
        InputState[Hand].bLowerWasDown = Lower;
        return;
    }
    if (InputState[Hand].bSelectorOpen || HadSelector || HandCarrying(Hand))
    {
        StopWeapon(Hand);
        Bridge.Hands[Hand].bTriggerArmed = false;
        InputState[Hand].bLowerConsumed = true;
        InputState[Hand].bLowerWasDown = Lower;
        return;
    }

    // Support-only carry remains support until the player deliberately moves
    // to the primary grip and presses the trigger. That press claims a grip;
    // it cannot also fire a shot. The next shot requires a released trigger.
    R = Inventory.Registry.GetSupport(Hand);
    if (R != None && R.PrimaryHand < 0 && TriggerEdge && Bridge.Hands[Hand].bTriggerArmed
        && Bridge.Hands[Hand].bGrip && Inventory.TryPromoteSupport(Hand))
    {
        Inventory.PlaceAll();
        RefreshWeapon(Hand);
        Bridge.Hands[Hand].bTriggerArmed = false;
    }
    // A primary on the shotgun grip keeps the rest of its input below; only
    // its trigger belongs to the shotgun (EffectiveTrigger is withheld there).
    if (SupportTriggerFire(Hand, Trigger, TriggerEdge) && Inventory.Registry.GetPrimary(Hand) == None)
    {
        InputState[Hand].bLowerWasDown = Lower;
        return;
    }
    R = Inventory.GetHeldForHand(Hand);
    if (R != None && R.IsCurrent() && R.PrimaryHand < 0)
    {
        // The foregrip carries this exact actor without granting fire. Its
        // reload button still operates the shared magazine/action session.
        if (InputState[Hand].bReloadPulse)
        { R.Item.StopFire(2); InputState[Hand].bReloadPulse = false; }
        Reload = (Bridge.NativeValidMask & Bridge.NativeGripActiveMask & (1 << Hand)) != 0
            && !Lower && InputState[Hand].bLowerWasDown && InputState[Hand].bLowerArmed
            && !InputState[Hand].bLowerConsumed && LowerTime[Hand] < 0.25;
        Reload = ResolveReloadTap(R, Hand, Reload, Lower);
        if (Reload)
        {
            DispatchReload(R, Hand);
            if (Reloads != None && Reloads.EnabledFor(R.Item) && !Reloads.bActive
                && R.Item != Reloads.RejectedGun && R.Item != Reloads.HandoffGun
                && Reloads.Supported(R.Item) && Reloads.MagazineReloading(R.Item))
            {
                if (InputState[Hand].bReloadPulse)
                { R.Item.StopFire(2); InputState[Hand].bReloadPulse = false; }
                Reloads.Begin(R, Hand);
            }
        }
        InputState[Hand].bLowerWasDown = Lower;
        return;
    }
    // Blast Brawlers: either gauntlet's trigger is its own blast, including the
    // implicit off-hand glove, which has no primary runtime below.
    if (Brawler != None) Brawler.UpdateHand(Hand, Trigger, TriggerEdge);
    R = Inventory.Registry.GetPrimary(Hand);
    W = LastWeapon[Hand];
    LogBlockedTrigger(Hand, R, W, TriggerEdge);
    if (R == None || W == None || R.Presenter == None
        || !R.Presenter.bCalibrated || R.Presenter.NativeWeaponReady == 0)
    {
        StopWeapon(Hand);
        // Empty/support-only hands still observe trigger release so a later
        // deliberate support promotion can be armed. Unready primaries may
        // never begin firing just because calibration finishes under a hold.
        if (W != None) Bridge.Hands[Hand].bTriggerArmed = false;
        InputState[Hand].bLowerConsumed = true;
        InputState[Hand].bLowerWasDown = Lower;
        return;
    }
    if (InputState[Hand].bReloadPulse) { W.StopFire(2); InputState[Hand].bReloadPulse = false; }
    Melee = W.IsA('KFWeap_MeleeBase');
    Physical = R.Presenter.PhysicalMelee != None;
    PhysicalMelee = Physical && R.Presenter.ActiveProfile >= 0
        && R.Presenter.ActiveProfile < R.Presenter.WeaponProfiles.Length
        && !R.Presenter.WeaponProfiles[R.Presenter.ActiveProfile].bFirearm;
    EffectiveTrigger = Trigger && Bridge.Hands[Hand].bTriggerArmed && InputState[Hand].StockReloadWeapon == None;
    // R20: the shotgun-grip primary's trigger fired the shotgun above.
    if (ShotgunGripRuntime(Hand) == R) EffectiveTrigger = false;
    // A firearm trigger arriving during the axe's block exit must survive
    // that stock cooldown. Retry only while this physical trigger stays held.
    if (EffectiveTrigger && W.Class == class'KFWeap_Rifle_FrostShotgunAxe'
        && (W.IsInState('MeleeBlocking') || W.IsInState('BlockingCooldown')))
    { W.StopFire(1); EffectiveTrigger = false; }
    // VRBrawlerBlast owns the Brawlers' trigger; the stock attack never runs.
    if (class'VRBrawlerBlast'.static.Handles(W)) EffectiveTrigger = false;
    // The free hand pinches/draws the bow string. The riser trigger must not
    // start the desktop charge, including modifier/secondary fire paths.
    if (Bow != None && Bow.Handles(W)) EffectiveTrigger = false;
    if (InputState[Hand].ModeHoldRuntime != None
        && (InputState[Hand].ModeHoldRuntime != R || R.PrimaryHand != Hand || !R.HasModeInputPose()
            || R.OwnershipRevision != InputState[Hand].ModeHoldOwnership
            || Bridge.NativeCalibrationEpoch != InputState[Hand].ModeHoldCalibration
            || Bridge.NativeRoomSpaceEpoch != InputState[Hand].ModeHoldRoomSpace))
        ClearModeHold(Hand);
    if (Lower && !InputState[Hand].bLowerWasDown && InputState[Hand].bLowerArmed
        && !InputState[Hand].bLowerConsumed && !Physical && R.AlternateKind() == 1
        && bTriggerReleased && bPreviousTriggerReleased && R.HasModeInputPose())
    {
        InputState[Hand].ModeHoldRuntime = R;
        InputState[Hand].ModeHoldOwnership = R.OwnershipRevision;
        InputState[Hand].ModeHoldCalibration = Bridge.NativeCalibrationEpoch;
        InputState[Hand].ModeHoldRoomSpace = Bridge.NativeRoomSpaceEpoch;
    }
    if (Lower && InputState[Hand].bLowerArmed && LowerTime[Hand] >= 0.25)
    {
        // A long press never becomes a reload tap, including a rejected mode
        // change. Recovery may finish during this same hold; no request may
        // survive release, a trigger squeeze, input loss or a binding change.
        InputState[Hand].bLowerConsumed = true;
        if (InputState[Hand].ModeHoldRuntime == R && R.CanToggleMode())
        {
            ClearModeHold(Hand);
            // A selector detent needs a distinct mechanical click rather
            // than the lighter generic menu/hand-selection acknowledgement.
            if (R.ToggleMode(InputSample)) Bridge.QueueHandHaptic(1 << Hand, 0.5, 0.045);
        }
    }
    // Releasing the modifier ends secondary fire and requires trigger release.
    if (InputState[Hand].bSecondaryAction && Trigger
        && (!Lower || (!Melee && R.AlternateKind() == 2 && !TriggerEdge)))
    {
        Bridge.Hands[Hand].bTriggerArmed = false;
        EffectiveTrigger = false;
    }
    if (!Melee && R.AlternateKind() >= 2)
    {
        // R61: with A/X + TRIGGER FIRES LAUNCHER off, a gun with a launcher
        // trigger of its own fires its secondary only from that trigger grip;
        // the trigger fires the rifle, and the held A/X is still consumed so
        // its release is not read as a reload press.
        if (Lower && InputState[Hand].bLowerArmed && TriggerEdge && EffectiveTrigger
            && Bridge.bLauncherTriggerOnly && class'VRSecondaryReloadCatalog'.static.SupportTriggerFires(W.Class))
            InputState[Hand].bLowerConsumed = true;
        // The syringe has no X/A + trigger self-heal (Kvasir94, 2026-11-10:
        // "remove this method"): it heals at the chest or a teammate on the
        // plain trigger. The pull is swallowed whole: no heal, no reload tap
        // on the modifier's release, and the trigger re-arms once released.
        else if (Lower && InputState[Hand].bLowerArmed && TriggerEdge && EffectiveTrigger
            && W.IsA('KFWeap_Healer_Syringe'))
        {
            InputState[Hand].bLowerConsumed = true;
            InputState[Hand].bSecondaryAction = true;
            FireMode[Hand] = -1;
        }
        else if (Lower && InputState[Hand].bLowerArmed && TriggerEdge && EffectiveTrigger)
        {
            InputState[Hand].bLowerConsumed = true;
            CancelSprint();
            FireMode[Hand] = R.SecondaryFireMode();
            InputState[Hand].bSecondaryAction = true;
            if (Reloads != None && Reloads.BlocksFire(W, true))
            { FireMode[Hand] = -1; Reloads.Pulse(1 << Hand, 0.08, 0.01); }
            else if (Reloads != None && Reloads.AutomaticButtonRequired(W)
                && Reloads.ClassicEmptyTrigger(W, FireMode[Hand]))
            { DispatchReload(R, Hand); FireMode[Hand] = -1; }
            else if (Reloads != None && Reloads.AutomaticButtonRequired(W)
                && Reloads.DryFireInstead(W, FireMode[Hand])) FireMode[Hand] = -1;
            else if (Reloads != None && Reloads.Vampire != None
                && Reloads.Vampire.TryEmptyFire(W, FireMode[Hand])) FireMode[Hand] = -1;
            else if (Reloads != None && Reloads.ServerMagazine != None
                && Reloads.ServerMagazine.TryEmptyFire(W, FireMode[Hand])) FireMode[Hand] = -1;
            else if (EmptySecondaryTrigger(R, W, FireMode[Hand])) FireMode[Hand] = -1;
            else if (VRTrackedWeapon(W) == None) R.StartAction(byte(FireMode[Hand]));
        }
        if (InputState[Hand].bSecondaryAction)
        {
            EffectiveTrigger = EffectiveTrigger && Lower && InputState[Hand].bLowerArmed;
            if (R.AlternateKind() == 2) EffectiveTrigger = EffectiveTrigger && TriggerEdge;
        }
    }
    if (Physical) R.Presenter.PhysicalMelee.SetExplosiveIntent(EffectiveTrigger);
    // Ordinary physical melee owns contact and damage through its swept head;
    // stock DEFAULT/HEAVY attacks pin the desktop animation to the grip. A
    // trigger-charged physical weapon likewise owns its trigger through
    // SetExplosiveIntent. Firearm-melee profiles retain their stock/special
    // routes (Frost Fang, Mosin and Eviscerator included).
    if (!PhysicalMelee && (!Physical || !R.Presenter.PhysicalMelee.bTriggerCharge)
        && EffectiveTrigger && !InputState[Hand].bTriggerWasDown && !InputState[Hand].bSecondaryAction)
    {
        R.SyncStockMode();
        FireMode[Hand] = (R.AlternateKind() == 1 && !R.IsActionToggle()) ? int(R.SelectedMode) : 0;
        if (Melee && Lower && InputState[Hand].bLowerArmed && TriggerEdge)
        {
            // The Frost Fang, Mosin and Bladed Pistol have no heavy attack; their stock bash is the stab.
            FireMode[Hand] = (W.IsA('KFWeap_Rifle_FrostShotgunAxe') || W.IsA('KFWeap_Rifle_MosinNagant')
                || W.IsA('KFWeap_Pistol_Bladed')) ? class'KFWeapon'.const.BASH_FIREMODE : 5;
            InputState[Hand].bLowerConsumed = true;
            InputState[Hand].bSecondaryAction = true;
        }
        else if (W.IsA('KFWeap_Healer_Syringe')
            && VSize(Bridge.PalmPosition(Hand) - (Bridge.HeadPosition - vect(0,0,35))) < 32)
            FireMode[Hand] = 1;
        if (InputState[Hand].bParrying) { W.StopFire(1); InputState[Hand].bParrying = false; }
        // The stock reload must end before its one magazine-out chamber shot.
        if (Reloads != None) Reloads.PrepareMagazineOutFire(W, FireMode[Hand]);
        // Retry only while the physical trigger remains held. Do not send
        // fire across an unacknowledged paired reload cancellation.
        if (Reloads != None && Reloads.HipChamberShotWaiting(W))
        { EffectiveTrigger = false; FireMode[Hand] = -1; }
        // A deployable's trigger is held through the swing and thrown on release.
        else if (FireMode[Hand] == 0 && class'VRDeployableThrow'.static.Handles(W)) Deployables.Begin(Hand, W);
        // The trigger stops a shell reload; the owed cycle still withholds the shot.
        else if (Reloads != None && Reloads.StopShellReloadForCycle(W))
        { FireMode[Hand] = -1; Reloads.Pulse(1 << Hand, 0.08, 0.01); }
        // Manual pump: no shot until the fore-end has been worked. A faint
        // click says the press was heard; release has nothing to stop.
        else if (Reloads != None && Reloads.BlocksFire(W))
        {
            FireMode[Hand] = -1;
            Reloads.Pulse(1 << Hand, 0.08, 0.01);
        }
        // Button style is stock (R33): two different guns held take the
        // button's own automatic reload, exactly as X/A does.
        else if (Reloads != None && Reloads.AutomaticButtonRequired(W)
            && Reloads.ClassicEmptyTrigger(W, FireMode[Hand]))
        { DispatchReload(R, Hand); FireMode[Hand] = -1; }
        // Physical reloads: an empty gun clicks instead of starting the stock
        // automatic reload (X/A or the pouch reloads), or with EMPTY TRIGGER
        // RELOADS on the press is the X/A request itself, hand rules and all.
        else if (Reloads != None && Reloads.DryFireInstead(W, FireMode[Hand])) FireMode[Hand] = -1;
        else if (Reloads != None && Reloads.EmptyTriggerReloads() && Reloads.EmptyTriggerApplies(W, FireMode[Hand]))
        {
            Reloads.PlayDryFire(W, FireMode[Hand]);
            DispatchReload(R, Hand);
            FireMode[Hand] = -1;
        }
        // The button-only Husk Cannon keeps its stock empty-trigger reload in
        // every style (R10, #190) and falls through to StartAction below.
        else if (Reloads != None && Reloads.Enabled() && !Bridge.bEmptyTriggerReloads && !Reloads.UsesPhysicalReload(R)
            && W.Class != class'KFWeap_HuskCannon' && FireMode[Hand] >= 0 && FireMode[Hand] <= 1 && W.GetAmmoType(byte(FireMode[Hand])) == 0
            && !W.HasAmmo(byte(FireMode[Hand])) && W.CanReload())
        { Reloads.PlayDryFire(W, FireMode[Hand]); FireMode[Hand] = -1; }
        // Physical reloads off: an empty split-pair member's automatic reload
        // is the same authority-fenced stock request as its reload button.
        // The authority's fence otherwise refused it in Solo after the first
        // reload while a client still auto-reloaded online.
        else if (Reloads != None && !Reloads.UsesPhysicalReload(R)
            && class'VRInteractiveReload'.static.PairedAuthorityNeeded(W)
            && FireMode[Hand] >= 0 && FireMode[Hand] <= 1 && W.GetAmmoType(byte(FireMode[Hand])) == 0
            && !W.HasAmmo(byte(FireMode[Hand])) && W.CanReload() && class'VRWeaponRuntime'.static.StockIdle(W))
        {
            if (W.WeaponDryFireSnd.Length > 0) W.WeaponPlaySound(W.WeaponDryFireSnd[0]);
            TryStockPairedReload(R, Hand);
            FireMode[Hand] = -1;
        }
        else if (VRTrackedWeapon(W) == None) R.StartAction(byte(FireMode[Hand]));
    }
    if (!EffectiveTrigger && InputState[Hand].bTriggerWasDown)
    {
        if (Deployables.IsHeld(Hand)) Deployables.Release(Hand);
        if (VRTrackedWeapon(W) == None && FireMode[Hand] >= 0 && !(Bow != None && Bow.Handles(W))) W.StopFire(byte(FireMode[Hand]));
        FireMode[Hand] = -1;
        InputState[Hand].bSecondaryAction = false;
    }
    // A secondary action lasts one trigger pull. A pull the modifier gate
    // swallowed never set bTriggerWasDown, so without this the latch stayed on
    // and ate every later pull of an X/A+trigger gun (#145).
    if (!Trigger) InputState[Hand].bSecondaryAction = false;
    // The mode is latched at the trigger edge: releasing a modifier while
    // holding the trigger never starts an unexpected second action.
    // No block button on any melee weapon (melee spec G5): guards are
    // physical. Release a block an older input state may still hold.
    WantParry = false;
    if (InputState[Hand].bParrying)
    {
        W.StopFire(1);
        InputState[Hand].bParrying = false;
    }
    if (WantParry) InputState[Hand].bLowerConsumed = true;
    // Stock Ion Thruster maps reload to its charged ultimate. Preserve that
    // deliberate action while ordinary light/heavy cuts remain physical.
    Reload = (!Melee || W.UsesAmmo() || KFWeap_Edged_IonThruster(W) != None)
        && !Lower && InputState[Hand].bLowerWasDown && InputState[Hand].bLowerArmed
        && !InputState[Hand].bLowerConsumed && LowerTime[Hand] < 0.25;
    if (Bow != None && Bow.Handles(W) && Bow.Phase != 0) Reload = false;
    // Melee spec M26: a tap folds or unfolds the Scythe, stock's reload key
    // for it, on either hand holding it. Nothing else of a reload runs.
    if (class'VRScytheFold'.static.Is(W) && !Lower && InputState[Hand].bLowerWasDown && InputState[Hand].bLowerArmed
        && !InputState[Hand].bLowerConsumed && LowerTime[Hand] < 0.25)
        Bridge.ToggleScytheFold(W, Hand);
    Reload = ResolveReloadTap(R, Hand, Reload, Lower);
    bReloadWasRunning = Bridge.PC.bRun != 0 && !EffectiveTrigger;
    if ((EffectiveTrigger && !InputState[Hand].bTriggerWasDown) || WantParry) CancelSprint();
    UpdateAuthoredReload(R, Hand);
    if (!Reload && !Melee) GestureEject(R, Hand);
    if (VRTrackedWeapon(W) != None) UpdateTrackedItem(R, Hand, EffectiveTrigger, Reload);
    else if (Reload && CrossHandTarget(R, Hand) != None) DispatchReload(CrossHandTarget(R, Hand), 1 - Hand);
    else if (Reload) DispatchReload(R, Hand);
    if (Reload)
    {
        // Preflight now so a button reload preserves sprint only after the
        // physical path actually accepts it; rejected/alt/dual reloads pause.
        if (Reloads != None && Reloads.EnabledFor(W) && !Reloads.bActive
            && W != Reloads.RejectedGun && W != Reloads.HandoffGun
            && Reloads.Supported(W) && Reloads.MagazineReloading(W))
        {
            // Stock accepted this press. End its pulse before preflight can
            // complete or reject the physical session and reenter Active.
            if (InputState[Hand].bReloadPulse)
            { W.StopFire(2); InputState[Hand].bReloadPulse = false; }
            Reloads.Begin(R, Hand);
        }
        if (Reloads != None && Reloads.AllowsSprint(W))
        {
            // Stock WeaponSprinting.BeginFire can stop the pawn while it
            // starts the reload. Restore the existing run request immediately.
            if (bReloadWasRunning)
            { Bridge.PC.bRun = 1; Inventory.SetSprinting(true); }
        }
        else CancelSprint();
    }
    InputState[Hand].bTriggerWasDown = EffectiveTrigger;
    InputState[Hand].bLowerWasDown = Lower;
    Bridge.Hands[Hand].bTrigger = EffectiveTrigger;
}

function ClearReloadTap(int Hand)
{
    InputState[Hand].ReloadTapRuntime = None;
    InputState[Hand].ReloadTapWeapon = None;
    InputState[Hand].ReloadTapDeadline = 0;
    InputState[Hand].bReloadSecondPress = false;
}

// Both carrying roles use the same reload admission and stock payment paths.
// A firearm in each hand: the stick hand has no thumb free for X/A.
function bool BothHandsFirearms()
{
    local VRWeaponRuntime Left, Right;
    Left = Inventory.Registry.GetPrimary(0);
    Right = Inventory.Registry.GetPrimary(1);
    return Left != None && Right != None && Left.Item != Right.Item && FirearmHeld(Left) && FirearmHeld(Right);
}

function bool FirearmHeld(VRWeaponRuntime R)
{
    local int P;
    if (R == None || R.Item == None || R.Item.bDeleteMe || R.Item.MySkelMesh == None) return false;
    P = Bridge.FindWeaponProfile(R.Item);
    return P >= 0 && P < Bridge.WeaponProfiles.Length && Bridge.WeaponProfiles[P].bFirearm;
}

// A loaded magazine that is not full, on a gun no reload owns yet.
function bool EjectWanted(VRWeaponRuntime R)
{
    local KFWeapon W;
    if (!FirearmHeld(R) || R.MagazineOut()) return false;
    W = R.Item;
    if (W.MagazineCapacity[0] <= 0 || W.AmmoCount[0] >= W.MagazineCapacity[0]) return false;
    if (Reloads != None && ((Reloads.bActive && Reloads.Gun == W) || Reloads.DualCylinderOwns(W))) return false;
    return true;
}

// Two guns: the A/X of this hand reloads the other hand's gun while the two
// touch (VRHandsBridge.bCrossHandEject), for the hand with no thumb free.
function VRWeaponRuntime CrossHandTarget(VRWeaponRuntime R, int Hand)
{
    local VRWeaponRuntime O;
    local vector RootA, AxisA, RootB, AxisB;
    local quat Q;
    if (!Bridge.bCrossHandEject || !BothHandsFirearms() || !FirearmHeld(R)) return None;
    O = Inventory.Registry.GetPrimary(1 - Hand);
    if (!FirearmHeld(O) || !O.IsCurrent()) return None;
    class'VRBodyReloadAction'.static.GunFrame(R, RootA, Q, AxisA);
    class'VRBodyReloadAction'.static.GunFrame(O, RootB, Q, AxisB);
    if (class'VRCylinderSession'.static.SegmentDistance(RootB, RootA - AxisA * 8, RootA + AxisA * 28) <= 12
        || class'VRCylinderSession'.static.SegmentDistance(RootB + AxisB * 14, RootA - AxisA * 8, RootA + AxisA * 28) <= 12
        || VSize(Bridge.PalmPosition(1 - Hand) - (RootA + AxisA * 10)) <= 14) return O;
    return None;
}

// Two guns in hand: a sharp snap of the muzzle down (bFlickEject), or the gun
// brought to its pouch (bPouchSwapEject), drops the magazine as X/A would.
function GestureEject(VRWeaponRuntime R, int Hand)
{
    local vector Root, Bore;
    local quat Q;
    local float Now, DT, Speed;
    local bool bAtPouch;
    StrikeEject(R, Hand);
    if (!FirearmHeld(R) || (!Bridge.bFlickEject && !Bridge.bPouchSwapEject)) return;
    Now = Bridge.WorldInfo.RealTimeSeconds;
    class'VRBodyReloadAction'.static.GunFrame(R, Root, Q, Bore);
    DT = Now - LastBoreTime[Hand];
    Speed = 0;
    if (DT > 0 && DT < 0.1) Speed = Acos(FClamp(Bore dot LastBore[Hand], -1, 1)) / DT;
    LastBore[Hand] = Bore; LastBoreTime[Hand] = Now;
    if (!BothHandsFirearms()) { bPouchSwapArmed[Hand] = 0; return; }
    if (Bridge.bPouchSwapEject && Reloads != None)
    {
        bAtPouch = VSize(Bridge.PalmPosition(Hand) - Bridge.AmmoPouchPosition(Hand, class'VRInteractiveReload'.default.BeltOffset))
            <= Reloads.BeltRadius;
        if (!bAtPouch && VSize(Bridge.PalmPosition(Hand) - Bridge.AmmoPouchPosition(Hand, class'VRInteractiveReload'.default.BeltOffset))
            > Reloads.BeltRadius * 1.3) bPouchSwapArmed[Hand] = 1;
    }
    if (Now < EjectCooldownUntil[Hand] || !EjectWanted(R)) return;
    if ((Bridge.bFlickEject && Bore.Z < -0.5 && Speed >= FlickEjectSpeed)
        || (bAtPouch && bPouchSwapArmed[Hand] != 0))
    {
        bPouchSwapArmed[Hand] = 0;
        EjectCooldownUntil[Hand] = Now + EjectCooldown;
        `log("KF2VR_GESTURE_EJECT hand=" $ Hand @ "weapon=" $ R.Item.Class @ (bAtPouch ? "pouch" : "flick") @ "speed=" $ Speed);
        DispatchReload(R, Hand);
    }
}

function float ChestScale()
{
    if (ChestPlacing) return ChestPlaceScale;
    return class'VRHandsBridge'.static.KnockValue(Bridge.ChestZoneScale, 1);
}

function BeginChestPlacement(int Hand)
{
    // Read the saved size before ChestPlacing makes ChestScale() answer with
    // ChestPlaceScale itself (0 on the first placement: an invisible zone
    // until a stick grew it past the 0.5 floor).
    ChestPlaceScale = ChestScale();
    ChestPlaceShift = Bridge.ChestKnockShift;
    ChestPlaceHand = Clamp(Hand, 0, 1);
    ChestPlacing = true;
    bChestPlaceTriggerUp[0] = 0; bChestPlaceTriggerUp[1] = 0;
    bChestPlaceCancelUp[0] = 0; bChestPlaceCancelUp[1] = 0;
    Bridge.QueueHandHaptic(3, 0.25, 0.035);
}

// Buttons must be seen up once: the menu click is still held.
function ChestPlacementInput(int Hand, bool Trigger, bool Cancel)
{
    if (!Trigger) bChestPlaceTriggerUp[Hand] = 1;
    if (!Cancel) bChestPlaceCancelUp[Hand] = 1;
    if (Cancel && bChestPlaceCancelUp[Hand] != 0)
    {
        ChestPlacing = false;
        if (Bridge.PC != None) Bridge.PC.ClientMessage("Chest zone unchanged.");
        return;
    }
    if (!Trigger || bChestPlaceTriggerUp[Hand] == 0) return;
    Bridge.ChestKnockShift = ChestPlaceShift;
    Bridge.ChestZoneScale = ChestPlaceScale;
    Bridge.SavePreferences();
    ChestPlacing = false;
    Bridge.QueueHandHaptic(1 << Hand, 0.5, 0.05);
    if (Bridge.PC != None) Bridge.PC.ClientMessage("Chest zone saved.");
}

// The zone's front centre rides the placing hand's palm in the body frame,
// up and down and forward and back only (it stays centred on the body); the
// hand squeezing its grip alone takes over. Either stick sizes it.
function UpdateChestPlacement(float DeltaTime)
{
    local vector L;
    local float Y;
    local int H;
    if (!ChestPlacing) return;
    if ((Bridge.NativeValidMask & 3) == 0) { ChestPlacing = false; return; }
    if ((Bridge.NativeGripMask & (1 << (1 - ChestPlaceHand))) != 0 && (Bridge.NativeGripMask & (1 << ChestPlaceHand)) == 0)
        ChestPlaceHand = 1 - ChestPlaceHand;
    L = QuatRotateVector(QuatInvert(QuatFromRotator(Bridge.BodyYaw())), Bridge.PalmPosition(ChestPlaceHand) - Bridge.BodyPivot())
        - ChestBase();
    ChestPlaceShift.X = FClamp(L.X, -12, 20);
    ChestPlaceShift.Y = 0;
    ChestPlaceShift.Z = FClamp(L.Z, -30, 20);
    for (H = 0; H < 2; ++H)
    {
        Y = H == 0 ? Bridge.LeftStickY : Bridge.RightStickY;
        if (Abs(Y) > 0.2 && Abs(Y) <= 1) ChestPlaceScale = FClamp(ChestPlaceScale * (1 + Y * DeltaTime * 0.8), 0.5, 2.0);
    }
}

// The chest zone's default front centre in the body frame: ChestFront ahead
// of the pivot at the chest contact's height (VRBodyReloadAction.ChestCentre).
function vector ChestBase()
{
    local vector Base;
    Base.X = ChestFront;
    Base.Z = -(38 - Bridge.BodyNeckLength);
    return Base;
}

// The zone's front centre in the body frame, as saved or being placed.
function vector ChestCentreLocal()
{
    local vector Shift;
    Shift = ChestPlacing ? ChestPlaceShift : Bridge.ChestKnockShift;
    Shift.Y = 0;
    return ChestBase() + Shift;
}

// The zone's front centre in the world.
function vector ChestCentre()
{
    return Bridge.BodyPivot() + QuatRotateVector(QuatFromRotator(Bridge.BodyYaw()), ChestCentreLocal());
}

// Half the zone's length along the curve, and its half height, as sized;
// the curve never wraps past 80 degrees each way.
function float ChestArc()
{
    return FMin(ChestHalfArc * ChestScale(), ChestRadius * 1.4);
}

function float ChestHeight()
{
    return ChestHalfHeight * ChestScale();
}

// A point in the chest zone's frame: X along the curve (to the body's right),
// Y out from the surface (negative inside it), Z up, about the front centre.
function vector ChestLocal(vector World)
{
    local vector L, Face;
    L = QuatRotateVector(QuatInvert(QuatFromRotator(Bridge.BodyYaw())), World - Bridge.BodyPivot()) - ChestCentreLocal();
    L.X += ChestRadius;
    Face.X = Atan2(L.Y, L.X) * ChestRadius;
    Face.Y = Sqrt(L.X * L.X + L.Y * L.Y) - ChestRadius;
    Face.Z = L.Z;
    return Face;
}

// Point I of the zone's outline, just proud of the surface: CHEST_ARC + 1
// points along the top edge from the right end to the left, then the bottom
// edge back, so consecutive points (and the last with the first) make the bars.
// Swell grows it about its centre.
function vector ChestOutlinePoint(int I, float Swell)
{
    local vector L;
    local float A, R;
    local int K;
    K = I;
    L.Z = ChestHeight() * Swell;
    if (I > CHEST_ARC) { K = 2 * CHEST_ARC + 1 - I; L.Z = -L.Z; }
    R = ChestRadius + 0.4;
    A = ChestArc() * Swell / ChestRadius * (1 - 2.0 * K / CHEST_ARC);
    L.X = R * Cos(A) - ChestRadius;
    L.Y = R * Sin(A);
    return Bridge.BodyPivot() + QuatRotateVector(QuatFromRotator(Bridge.BodyYaw()), ChestCentreLocal() + L);
}

// The slide waiting on a body rack (VRInteractiveReload.BodyFinishReady): the
// chest is its rack, never a knock, until it has been racked.
function bool RackOwnsChest(VRWeaponRuntime R)
{
    return Reloads != None && R != None && Reloads.Gun == R.Item && Reloads.BodyFinishReady();
}

// Two guns in hand. A gun knocked by the other one -- the striker clearly
// faster, coming in from outside contact -- drops its magazine. A gun knocked
// back into the chest zone and held there a moment drops it while still in
// the hand: holstering lets the gun go, so it never counts.
function StrikeEject(VRWeaponRuntime R, int Hand)
{
    local VRWeaponRuntime O;
    local vector Root, Axis, ORoot, OAxis, Palm, Target, OPalm, OMuzzle, Heel;
    local quat Q;
    local float Now, DT, Near, Reach, Need, Closing, Inward, Slide;
    local bool bKnock;
    local bool bContact, bChest, bWasChest;
    local string Why;
    Now = Bridge.WorldInfo.RealTimeSeconds;
    if (!FirearmHeld(R)) { ChestStrikeTime[Hand] = 0; bGunContact[Hand] = 0; bAtChest[Hand] = 0; return; }
    class'VRBodyReloadAction'.static.GunFrame(R, Root, Q, Axis);
    Palm = Bridge.PalmPosition(Hand);
    DT = Now - LastStrikeTime[Hand];
    GunSpeed[Hand] = 0; PalmSpeed[Hand] = 0;
    if (DT > 0 && DT < 0.1)
    {
        GunSpeed[Hand] = VSize(Root - LastGunRoot[Hand]) / DT;
        PalmSpeed[Hand] = VSize(Palm - LastStrikePalm[Hand]) / DT;
    }
    if (PalmSpeed[Hand] >= PeakSpeed[Hand] || Now - PeakAt[Hand] > 0.12)
    { PeakSpeed[Hand] = PalmSpeed[Hand]; PeakAt[Hand] = Now; }
    LastGunRoot[Hand] = Root; LastStrikePalm[Hand] = Palm; LastStrikeTime[Hand] = Now;
    if (!BothHandsFirearms()) { ChestStrikeTime[Hand] = 0; bGunContact[Hand] = 0; bAtChest[Hand] = 0; return; }
    if (Bridge.bGunStrikeEject)
    {
        O = Inventory.Registry.GetPrimary(1 - Hand);
        if (FirearmHeld(O))
        {
            // The heel of the other gun's grip (or its hand) knocks the back of
            // this gun's slide; a revolver is knocked on the muzzle to break it
            // open, and there any part of the other gun counts.
            class'VRBodyReloadAction'.static.GunFrame(O, ORoot, Q, OAxis);
            Target = KnockTarget(R, Root, Axis);
            OPalm = Bridge.PalmPosition(1 - Hand);
            OMuzzle = MuzzlePoint(O, ORoot, OAxis);
            Heel = OPalm - (OMuzzle - OAxis * ((OMuzzle - OPalm) dot OAxis));
            Heel = VSize(Heel) > 1 ? OPalm + Normal(Heel) * 5 : OPalm;
            // The back half of the slide, not one point: rear stop to grip.
            if (class'VRBreakCatalog'.static.CylinderReload(R.Item))
                Near = FMin(FMin(VSize(Heel - Target), VSize(OPalm - Target)),
                    class'VRCylinderSession'.static.SegmentDistance(Target, ORoot - OAxis * 8, OMuzzle));
            else
                Near = FMin(class'VRCylinderSession'.static.SegmentDistance(Heel, Target, Target + Axis * 8),
                    class'VRCylinderSession'.static.SegmentDistance(OPalm, Target, Target + Axis * 8));
            Reach = class'VRHandsBridge'.static.KnockValue(Bridge.KnockReach, 10);
            Need = class'VRHandsBridge'.static.KnockValue(Bridge.KnockSpeed, 110);
            bContact = Near <= Reach;
            // A knock closes on the target fast; guns that brush or turn
            // against each other slide along it. Peaks over 0.12 s, since an
            // impact stops the hand.
            Closing = 0; if (DT > 0 && DT < 0.1) Closing = (LastNear[Hand] - Near) / DT;
            LastNear[Hand] = Near;
            if (Closing >= ClosePeak[Hand] || Now - ClosePeakAt[Hand] > 0.12)
            { ClosePeak[Hand] = Closing; ClosePeakAt[Hand] = Now; }
            if (bContact && bGunContact[Hand] == 0) ContactSince[Hand] = Now;
            // Both guns may swing into the knock (a revolver's muzzle is met
            // halfway): the closing speed between them decides, not which
            // hand moved; turning guns that rub slide and barely close.
            bKnock = bContact && Now - ContactSince[Hand] <= 0.15 && ClosePeak[Hand] >= Need
                && PeakSpeed[1 - Hand] >= Need * 0.5;
            if (bContact && bGunContact[Hand] == 0 && !bKnock && EjectWanted(R) && Now >= EjectCooldownUntil[Hand])
                `log("KF2VR_GESTURE_EJECT hand=" $ Hand @ "weapon=" $ R.Item.Class @ "gun-strike-refused speed="
                    $ PeakSpeed[1 - Hand] @ "closing=" $ ClosePeak[Hand] @ "need=" $ Need @ "own=" $ PalmSpeed[Hand]);
            if (bKnock && Now >= EjectCooldownUntil[Hand] && EjectWanted(R))
            {
                EjectCooldownUntil[Hand] = Now + EjectCooldown;
                `log("KF2VR_GESTURE_EJECT hand=" $ Hand @ "weapon=" $ R.Item.Class @ "gun-strike speed=" $ PeakSpeed[1 - Hand]
                    @ "closing=" $ ClosePeak[Hand] @ "near=" $ Near);
                KnockFlash(Target, Axis);
                MuzzleFlashAt[Hand] = Now;
                KnockPattern(3);
                DispatchReload(R, Hand);
            }
            bGunContact[Hand] = byte(bContact);
        }
    }
    // The slide waiting on a rack: the chest racks it (VRBodyReloadAction
    // contact 1), so nothing is judged here until it is racked.
    if (!Bridge.bChestStrikeEject || RackOwnsChest(R)) { bAtChest[Hand] = 0; return; }
    // The chest zone: any part of the gun driven back INTO it fast, then held
    // there a moment, drops the magazine (ChestKnockRefusal). Speeds are those
    // of the touching part itself in the zone's frame: a gun swept across the
    // chest moves along the surface, and a part coming over the zone's edge
    // never counts.
    Near = SampleChestEntry(R, Hand, Root, Axis, Inward, Slide);
    // A gun swept along the chest brushes it at 100 or so; deliberate knocks
    // in the logs land at 270 and up, so the chest asks half again the knock
    // speed.
    Need = class'VRHandsBridge'.static.KnockValue(Bridge.KnockSpeed, 110) * ChestSpeedScale;
    if (Inward >= ChestInPeak[Hand] || Now - ChestInPeakAt[Hand] > ChestPeakHold)
    { ChestInPeak[Hand] = Inward; ChestSlideAtPeak[Hand] = Slide; ChestInPeakAt[Hand] = Now; }
    // The real chest stops the controller, often short of the zone: 37 of
    // 40 refused knocks crept in at 0-57 after the swing had already ended.
    // A gun brought fast to within ChestApproach of the surface counts as on
    // it, judged by its recent inward peak. That approach asks half again the
    // need: at the need itself, guns merely raised to the chest dropped
    // magazines (2026-12-02 headset test); real knocks land at 300 and up.
    bChest = Near <= 0 || (Near <= ChestApproach && ChestInPeak[Hand] >= Need * 1.5);
    bWasChest = bAtChest[Hand] != 0;
    if (bChest && !bWasChest)
    {
        ChestStrikeTime[Hand] = Now; ChestEntrySpeed[Hand] = ChestInPeak[Hand]; ChestEntrySlide[Hand] = ChestSlideAtPeak[Hand];
        bChestFired[Hand] = 0;
    }
    // Still on the surface and not yet judged: a stronger inward peak (the
    // knock landing a frame after the zone's edge) is taken instead.
    else if (bChest && bChestFired[Hand] == 0 && ChestInPeak[Hand] > ChestEntrySpeed[Hand])
    { ChestEntrySpeed[Hand] = ChestInPeak[Hand]; ChestEntrySlide[Hand] = ChestSlideAtPeak[Hand]; }
    bAtChest[Hand] = byte(bChest);
    // Judged every frame from KnockDwell after entry to ChestJudgeWindow
    // while on the surface; refused only at the window's end or on leaving.
    if (bChestFired[Hand] == 0 && (bChest || bWasChest) && Now - ChestStrikeTime[Hand] >= KnockDwell)
    {
        Why = ChestKnockRefusal(Hand, Need);
        if (Why != "")
        {
            if (!bChest || Now - ChestStrikeTime[Hand] >= ChestJudgeWindow)
            {
                bChestFired[Hand] = 1;
                `log("KF2VR_GESTURE_EJECT hand=" $ Hand @ "weapon=" $ R.Item.Class @ "chest-strike-refused reason=" $ Why
                    @ "speed=" $ ChestEntrySpeed[Hand] @ "slide=" $ ChestEntrySlide[Hand] @ "need=" $ Need
                    @ "ratio=" $ ChestSlideRatio @ "fill=" $ MagazineFill(R.Item)
                    @ "held=" $ (Now - ChestStrikeTime[Hand]) @ "left=" $ !bChest @ "wanted=" $ EjectWanted(R));
            }
        }
        else
        {
            bChestFired[Hand] = 1;
            if (Now >= EjectCooldownUntil[Hand] && EjectWanted(R))
            {
                EjectCooldownUntil[Hand] = Now + EjectCooldown;
                `log("KF2VR_GESTURE_EJECT hand=" $ Hand @ "weapon=" $ R.Item.Class @ "chest-strike speed=" $ ChestEntrySpeed[Hand]
                    @ "slide=" $ ChestEntrySlide[Hand] @ "ratio=" $ ChestSlideRatio @ "fill=" $ MagazineFill(R.Item)
                    @ "held=" $ (Now - ChestStrikeTime[Hand]));
                ChestFlashAt = Now;
                KnockRackLatch[Hand] = 1;
                KnockSeatHold[Hand] = 1;
                KnockPattern(1 << Hand);
                DispatchReload(R, Hand);
            }
        }
    }
}

// How deep a touch reaches into the chest zone or a hip rack face.
function float KnockDepth()
{
    return class'VRHandsBridge'.static.KnockValue(Bridge.KnockReach, 10) * 0.4;
}

// How far a point stands out from the chest surface, if it is over the zone;
// 99 off it.
function float ChestFaceGap(vector World, optional float Grow)
{
    local vector L;
    L = ChestLocal(World);
    if (Abs(L.X) > ChestArc() + Grow || Abs(L.Z) > ChestHeight() + Grow || L.Y < -ChestInside) return 99;
    return L.Y;
}

// The gun's nearest approach to the chest zone less the contact depth: zero
// or below is touching. Grip root, middle, muzzle and the hand all count.
function float GunChestGap(VRWeaponRuntime R, int Hand)
{
    local vector Root, Axis, Muzzle;
    local quat Q;
    class'VRBodyReloadAction'.static.GunFrame(R, Root, Q, Axis);
    Muzzle = MuzzlePoint(R, Root, Axis);
    return FMin(FMin(ChestFaceGap(Root), ChestFaceGap(Muzzle)),
        FMin(ChestFaceGap((Root + Muzzle) * 0.5), ChestFaceGap(Bridge.PalmPosition(Hand)))) - KnockDepth();
}

// The chest knock's entry sample. Returns the gun's gap to the chest zone as
// GunChestGap does (zero or below is touching). Inward and Slide are the
// speeds, into the surface and along it, of the part driving into it fastest
// (grip root, middle, muzzle or palm, any over the zone), each from its own
// last place in the zone's frame; both zero without a recent sample or with
// no part over the zone. The nearest part alone missed knocks landing with
// the muzzle while the grip already rested nearer; a gap taken as the least
// over several parts jumps when another part comes over the zone's edge,
// which read as a fast knock of a gun merely moved.
function float SampleChestEntry(VRWeaponRuntime R, int Hand, vector Root, vector Axis, out float Inward, out float Slide)
{
    local vector P[4], L, V;
    local float Now, DT, Best, W, H, In;
    local int I, Pick;
    local bool bRecent;
    Now = Bridge.WorldInfo.RealTimeSeconds;
    DT = Now - ChestSampleAt[Hand];
    bRecent = DT > 0 && DT < 0.1;
    ChestSampleAt[Hand] = Now;
    P[0] = Root;
    P[2] = MuzzlePoint(R, Root, Axis);
    P[1] = (Root + P[2]) * 0.5;
    P[3] = Bridge.PalmPosition(Hand);
    W = ChestArc();
    H = ChestHeight();
    Best = 99; Pick = -1; Inward = 0; Slide = 0;
    for (I = 0; I < 4; ++I)
    {
        L = ChestLocal(P[I]);
        if (Abs(L.X) <= W && Abs(L.Z) <= H && L.Y >= -ChestInside)
        {
            if (L.Y < Best) Best = L.Y;
            if (bRecent)
            {
                V = (L - ChestPointLocal[Hand * 4 + I]) / DT;
                In = -V.Y;
                if (Pick < 0 || In > Inward)
                { Inward = In; Slide = Sqrt(V.X * V.X + V.Z * V.Z); }
            }
            Pick = I;
        }
        ChestPointLocal[Hand * 4 + I] = L;
    }
    if (Pick < 0) { Inward = 0; Slide = 0; }
    return Best - KnockDepth();
}

// Why a chest knock just held on the surface does not drop the magazine, or
// empty if it does: it came in too slowly ("slow") or slid along the surface
// more than ChestSlideRatio times what it pressed into it ("slide").
function string ChestKnockRefusal(int Hand, float Need)
{
    if (ChestEntrySpeed[Hand] < Need) return "slow";
    if (ChestEntrySlide[Hand] > ChestEntrySpeed[Hand] * ChestSlideRatio) return "slide";
    return "";
}

// The right hip rack face's horizontal axes in the body frame: Out from the
// thigh's centre line through the face's centre, Along across the face
// (forward). Never facing the other leg.
function HipAxes(out vector FaceAlong, out vector FaceOut)
{
    FaceOut.X = HipOffset.X - ThighAxis.X; FaceOut.Y = FMax(HipOffset.Y - ThighAxis.Y, 0); FaceOut.Z = 0;
    if (VSize(FaceOut) < 2) FaceOut = vect(0, 1, 0);
    else FaceOut = FaceOut / VSize(FaceOut);
    FaceAlong.X = FaceOut.Y; FaceAlong.Y = -FaceOut.X; FaceAlong.Z = 0;
}

// A point in this hip's rack-face frame: X along the face, Y outward from it
// (negative inside the leg), Z up, about the face's centre (HipOffset, the
// left hip mirrored).
function vector HipLocal(vector World, int Hip)
{
    local vector Centre, L, FaceAlong, FaceOut, Face;
    Centre = HipOffset;
    if (Hip == 0) Centre.Y = -Centre.Y;
    L = QuatRotateVector(QuatInvert(QuatFromRotator(Bridge.BodyYaw())), World - Bridge.BodyPivot()) - Centre;
    if (Hip == 0) L.Y = -L.Y;
    HipAxes(FaceAlong, FaceOut);
    Face.X = L dot FaceAlong; Face.Y = L dot FaceOut; Face.Z = L.Z;
    return Face;
}

// How far a point stands out from a hip face, if it is over the face; 99 off it.
function float HipFaceGap(vector World, int Hip, optional float Grow)
{
    local vector L;
    L = HipLocal(World, Hip);
    if (Abs(L.X) > HipHalfWidth + Grow || Abs(L.Z) > HipHalfHeight + Grow || L.Y < -HipInside) return 99;
    return L.Y;
}

// The slide rack at a hip: the gun's nearest approach to that hip's face less
// the contact depth (zero or below is touching), counting the grip root,
// middle, muzzle, the holding hand and the slide's contact point. Either hip
// racks either gun.
function float HipRackGap(VRWeaponRuntime R, vector Point, int GunHand, int Hip, float Grow)
{
    local vector Root, Axis, Muzzle;
    local quat Q;
    class'VRBodyReloadAction'.static.GunFrame(R, Root, Q, Axis);
    Muzzle = MuzzlePoint(R, Root, Axis);
    return FMin(FMin(FMin(HipFaceGap(Root, Hip, Grow), HipFaceGap(Muzzle, Hip, Grow)),
        FMin(HipFaceGap((Root + Muzzle) * 0.5, Hip, Grow), HipFaceGap(Bridge.PalmPosition(GunHand), Hip, Grow))),
        HipFaceGap(Point, Hip, Grow)) - KnockDepth();
}

// The loaded magazine's fill in percent (100 with no magazine to read).
function float MagazineFill(KFWeapon W)
{
    if (W == None || W.MagazineCapacity[0] <= 0) return 100;
    return 100.0 * W.AmmoCount[0] / W.MagazineCapacity[0];
}

function vector MuzzlePoint(VRWeaponRuntime R, vector Root, vector Axis)
{
    local vector At;
    local rotator Rot;
    local name Socket;
    if (R.Presenter != None && R.Presenter.ActiveProfile >= 0
        && R.Presenter.ActiveProfile < R.Presenter.WeaponProfiles.Length)
    {
        Socket = R.Presenter.WeaponProfiles[R.Presenter.ActiveProfile].MuzzleSocket;
        if (Socket != '' && R.Item.MySkelMesh.GetSocketWorldLocationAndRotation(Socket, At, Rot)) return At;
    }
    return Root + Axis * 20;
}

// Where a knock on this gun counts: a revolver's muzzle dot (under the
// muzzle), otherwise the back of the slide (on the bore line, 2 UU behind the
// grip root).
function vector KnockTarget(VRWeaponRuntime R, vector Root, vector Axis)
{
    local vector Muzzle;
    if (class'VRBreakCatalog'.static.CylinderReload(R.Item)) return MuzzleDotPoint(R);
    Muzzle = MuzzlePoint(R, Root, Axis);
    return Muzzle - Axis * (((Muzzle - Root) dot Axis) + 2);
}

// The gun's up across the bore: from the muzzle towards the hammer where the
// rig has one, else the root bone's Z.
function vector GunUp(VRWeaponRuntime R, vector Muzzle, quat Q, vector Axis)
{
    local vector Up;
    if (R.Item.MySkelMesh.MatchRefBone('RW_Hammer') >= 0) Up = R.Item.MySkelMesh.GetBoneLocation('RW_Hammer') - Muzzle;
    else Up = QuatRotateVector(Q, vect(0,0,1));
    Up = Up - Axis * (Up dot Axis);
    if (VSize(Up) < 0.01) Up = vect(0,0,1) - Axis * Axis.Z;
    if (VSize(Up) < 0.01) return vect(0,0,1);
    return Normal(Up);
}

// The revolver's knock dot: a little behind the muzzle, just under the
// barrel.
function vector MuzzleDotPoint(VRWeaponRuntime R)
{
    local vector Root, Axis, Muzzle;
    local quat Q;
    local float S;
    class'VRBodyReloadAction'.static.GunFrame(R, Root, Q, Axis);
    Muzzle = MuzzlePoint(R, Root, Axis);
    S = Reloads != None ? Reloads.ScaleOf(R.Item) : 1.0;
    return Muzzle - Axis * (DOT_BACK * S) - GunUp(R, Muzzle, Q, Axis) * ((MuzzleCapRadius(R.Item) + DOT_DROP) * S);
}

function KnockFlash(vector At, vector Dir)
{
    Bridge.PlaySoundBase(AkEvent'WW_WEP_Bullet_Impacts.Play_Parry_Metal', true,,, At);
    if (Bridge.WorldInfo.MyEmitterPool != None)
        Bridge.WorldInfo.MyEmitterPool.SpawnEmitter(ParticleSystem'FX_Impacts_EMIT.FX_Parry_melee_01', At, rotator(Dir));
}

// A knock that dropped the magazine or opened the gun: three equal hard
// kicks. A seated magazine is two (VRMechanismHaptics.Seated), a slide or
// action home is a snap and a long buzz (VRMechanismHaptics.Ready).
function KnockPattern(int Mask)
{
    AddPulse(Mask, 0.00, 1.0, 0.045);
    AddPulse(Mask, 0.095, 1.0, 0.045);
    AddPulse(Mask, 0.19, 1.0, 0.045);
}

function AddPulse(int Mask, float Delay, float Strength, float Length)
{
    local int I;
    for (I = 0; I < ArrayCount(PatternMask); ++I)
        if (PatternMask[I] == 0)
        {
            PatternMask[I] = Mask; PatternAt[I] = Bridge.WorldInfo.RealTimeSeconds + Delay;
            PatternStrength[I] = Strength; PatternLength[I] = Length;
            return;
        }
}

function TickPatterns()
{
    local int I;
    for (I = 0; I < ArrayCount(PatternMask); ++I)
        if (PatternMask[I] != 0 && Bridge.WorldInfo.RealTimeSeconds >= PatternAt[I])
        {
            Bridge.QueueHandHaptic(PatternMask[I], PatternStrength[I], PatternLength[I]);
            PatternMask[I] = 0;
        }
}
function HideChestBars()
{
    local int I;
    for (I = 0; I < CHEST_BARS; ++I)
        if (ChestBar[I] != None) ChestBar[I].SetHidden(true);
}

// One thin bar of the zone outline from A to B (EngineMeshes.Cube, normalised
// by its half size measured at scale 1).
function PlaceChestBar(StaticMeshComponent C, vector A, vector B)
{
    local vector Scale3D;
    Scale3D.X = FMax(VSize(B - A), 0.1) / (CubeHalfSize * 2);
    Scale3D.Y = ChestBarThickness / (CubeHalfSize * 2);
    Scale3D.Z = Scale3D.Y;
    C.SetTranslation((A + B) * 0.5);
    C.SetRotation(rotator(B - A));
    C.SetScale(1);
    C.SetScale3D(Scale3D);
    C.SetHidden(false);
    C.ForceUpdate(true);
}

// The outline's brightness, 0.1 to 1 (VRHandsBridge.ChestZoneGlow, zero is
// 60%).
function float ChestGlow()
{
    return FClamp(class'VRHandsBridge'.static.KnockValue(Bridge.ChestZoneGlow, 60), 10, 100) / 100.0;
}

// Chest knocks on: the zone outlined in the action colour while both hands
// hold a gun (and always while placing): its curved top and bottom edges and
// upright sides just proud of the surface, brighter while either gun's
// magazine can drop, flaring on a knock. Opacity and glow each take the
// square root of ChestGlow, so the light seen scales with it. Built of bars,
// it reads from either side.
function UpdateChestMarks()
{
    local int I;
    local float Flash, Swell, Glow;
    local bool bShow, bLive;
    bShow = Reloads != None && (ChestPlacing
        || (Bridge.bChestStrikeEject && !Bridge.bHideChestZone && Bridge.bReloadHints && BothHandsFirearms()));
    if (bShow) { Reloads.EnsureVisuals(); bShow = Reloads.bRingMesh; }
    if (!bShow) { HideChestBars(); return; }
    if (ChestBar[0] == None)
    {
        ChestMarkMaterial = Reloads.MakeRingMaterial(Material(DynamicLoadObject(
            "ENV_Sanitarium_MAT.ENV_Sanitarium__Emmisive_Translucent_Decal", class'Material', true)),
            class'VRInteractionColours'.const.ROLE_ACTION);
        for (I = 0; I < CHEST_BARS; ++I)
            ChestBar[I] = Reloads.MakeComponent(StaticMesh'EngineMeshes.Cube', ChestMarkMaterial);
        if (CubeHalfSize <= 0)
        {
            ChestBar[0].SetScale(1); ChestBar[0].SetRotation(rot(0,0,0)); ChestBar[0].SetTranslation(vect(0,0,0));
            ChestBar[0].ForceUpdate(true);
            CubeHalfSize = ChestBar[0].Bounds.BoxExtent.X;
            if (CubeHalfSize < 1) CubeHalfSize = 128;
        }
    }
    Flash = FClamp(1 - (Bridge.WorldInfo.RealTimeSeconds - ChestFlashAt) / 0.35, 0, 1);
    bLive = ChestPlacing || EjectWanted(Inventory.Registry.GetPrimary(0)) || EjectWanted(Inventory.Registry.GetPrimary(1));
    Glow = Sqrt(ChestGlow());
    ChestMarkMaterial.SetScalarParameterValue('Scalar_Opacity', FClamp(((bLive ? 0.6 : 0.25) + 0.4 * Flash) * Glow, 0, 1));
    ChestMarkMaterial.SetScalarParameterValue('Scalar_Glow_Intensity', 1.5 * Glow);
    Swell = 1 + 0.1 * Flash;
    for (I = 0; I < CHEST_BARS; ++I)
        PlaceChestBar(ChestBar[I], ChestOutlinePoint(I, Swell), ChestOutlinePoint((I + 1 == CHEST_BARS) ? 0 : I + 1, Swell));
}

// Every knock mark hidden at once (a lost context). The knock tutorial hides
// them with the hands bridge that owns them.
function HideKnockMarks()
{
    HideChestBars();
    if (MuzzleCap[0] != None) MuzzleCap[0].SetHidden(true);
    if (MuzzleCap[1] != None) MuzzleCap[1].SetHidden(true);
}

// The muzzle end's half thickness across the bore, in the rig's units at
// scale 1: the knock dot sits DOT_DROP below it. Sizes come from each rig's
// cylinder (about 3.7 UU to the inch).
function float MuzzleCapRadius(KFWeapon W)
{
    local class<KFWeapon> C;
    C = class'VRBreakCatalog'.static.ProfileClass(W.Class);
    if (ClassIsChildOf(C, class'KFWeap_Pistol_Flare') || ClassIsChildOf(C, class'KFWeap_Pistol_HRGWinterbite')) return 2.1;
    if (ClassIsChildOf(C, class'KFWeap_Revolver_SW500') || ClassIsChildOf(C, class'KFWeap_HRG_Revolver_Buckshot')) return 2.0;
    if (ClassIsChildOf(C, class'KFWeap_HRG_CranialPopper') || ClassIsChildOf(C, class'KFWeap_Rifle_Hemogoblin')) return 1.9;
    if (ClassIsChildOf(C, class'KFWeap_Pistol_ChiappaRhino')) return 1.5;
    return 1.6;
}

// A small dot in the action colour just under the muzzle, blinking:
// where the other hand's heel knocks a revolver open. Flash swells it on a
// knock.
function PlaceMuzzleCap(VRWeaponRuntime R, int H, float Alpha, float Flash)
{
    local float Across;
    if (MuzzleCap[H] == None)
    {
        MuzzleCapMaterial[H] = Reloads.MakeRingMaterial(Material(DynamicLoadObject(
            "ENV_Sanitarium_MAT.ENV_Sanitarium__Emmisive_Translucent_Decal", class'Material', true)),
            class'VRInteractionColours'.const.ROLE_ACTION);
        MuzzleCapMaterial[H].SetScalarParameterValue('Scalar_Glow_Intensity', 2.5);
        MuzzleCap[H] = Reloads.MakeComponent(StaticMesh'EngineMeshes.Sphere', MuzzleCapMaterial[H]);
        if (SphereHalfSize <= 0)
        {
            MuzzleCap[H].SetScale(1); MuzzleCap[H].SetScale3D(vect(1,1,1));
            MuzzleCap[H].SetRotation(rot(0,0,0)); MuzzleCap[H].SetTranslation(vect(0,0,0));
            MuzzleCap[H].ForceUpdate(true);
            SphereHalfSize = MuzzleCap[H].Bounds.BoxExtent.X;
            if (SphereHalfSize < 1) SphereHalfSize = 50;
        }
    }
    // The gun may draw in the foreground group; the dot must draw with it.
    if (MuzzleCap[H].DepthPriorityGroup != R.Item.MySkelMesh.DepthPriorityGroup)
        MuzzleCap[H].SetDepthPriorityGroup(R.Item.MySkelMesh.DepthPriorityGroup);
    Across = DOT_RADIUS * Reloads.ScaleOf(R.Item) * (1 + 0.8 * Flash);
    MuzzleCapMaterial[H].SetScalarParameterValue('Scalar_Opacity', FClamp(Alpha, 0, 1));
    MuzzleCap[H].SetTranslation(MuzzleDotPoint(R));
    MuzzleCap[H].SetRotation(rot(0,0,0));
    MuzzleCap[H].SetScale(1);
    MuzzleCap[H].SetScale3D(vect(1,1,1) * (Across / SphereHalfSize));
    MuzzleCap[H].SetHidden(false);
    MuzzleCap[H].ForceUpdate(true);
}

// Gun knocks on, the muzzle dot on, reload hints on and a firearm in each
// hand: each held revolver or break gun shows its blinking dot
// (PlaceMuzzleCap), brighter while a knock there would drop something. Any
// condition gone hides it the same frame; so does a hidden gun.
function UpdateMuzzleMarks()
{
    local int H;
    local VRWeaponRuntime R;
    local float Flash, Blink;
    local bool bShow;
    bShow = Reloads != None && Bridge.bGunStrikeEject && !Bridge.bHideMuzzleDot && Bridge.bReloadHints
        && BothHandsFirearms();
    if (bShow) { Reloads.EnsureVisuals(); bShow = Reloads.bRingMesh; }
    // About 1.5 blinks a second.
    Blink = 0.5 + 0.5 * Sin(Bridge.WorldInfo.RealTimeSeconds * 9.4);
    for (H = 0; H < 2; ++H)
    {
        R = None;
        if (bShow) R = Inventory.Registry.GetPrimary(H);
        if (R == None || !FirearmHeld(R) || !class'VRBreakCatalog'.static.CylinderReload(R.Item)
            || R.Item.bHidden || R.Item.MySkelMesh.HiddenGame)
        {
            if (MuzzleCap[H] != None) MuzzleCap[H].SetHidden(true);
            continue;
        }
        Flash = FClamp(1 - (Bridge.WorldInfo.RealTimeSeconds - MuzzleFlashAt[H]) / 0.35, 0, 1);
        PlaceMuzzleCap(R, H, (EjectWanted(R) ? 0.25 + 0.6 * Blink : 0.08 + 0.17 * Blink) + Flash, Flash);
    }
}

function DispatchReload(VRWeaponRuntime R, int Hand)
{
    local float Now;
    Now = Bridge.WorldInfo.RealTimeSeconds;
    if (Hand >= 0 && Hand < 2)
    {
        if (QueuedDispatch[Hand] == None && Now >= LastDispatchAt[1 - Hand]
            && Now - LastDispatchAt[1 - Hand] < DispatchSpacing)
        {
            QueuedDispatch[Hand] = R;
            QueuedDispatchAt[Hand] = LastDispatchAt[1 - Hand] + DispatchSpacing;
            `log("KF2VR_RELOAD_PRESS hand=" $ Hand @ "queued-after-other-hand delay=" $ (QueuedDispatchAt[Hand] - Now));
            return;
        }
        LastDispatchAt[Hand] = Now;
    }
    // Names the pressing controller and the gun it reloads, so a reported
    // cross-hand press can be read from the session log.
    if (R != None && R.Item != None)
        `log("KF2VR_RELOAD_PRESS hand=" $ Hand @ "button=" $ (Hand == 0 ? "X" : "A") @ "weapon=" $ R.Item.Class
            @ "primary=" $ R.PrimaryHand @ "support=" $ R.SupportHand @ "ammo=" $ R.Item.AmmoCount[0]
            @ "session=" $ ((Reloads != None && Reloads.bActive) ? string(Reloads.Gun.Class) : "none"));
    if (Reloads != None && Reloads.TryAutomaticReload(R, Hand)) return;
    if (!QueueAuthoredReload(R, Hand) && (Reloads == None
        || ((Reloads.Brawlers == None || !Reloads.Brawlers.TryBegin(R, Hand))
            && (Reloads.Vampire == None || !Reloads.Vampire.TryBegin(R, Hand))
            && (Reloads.ServerMagazine == None || !Reloads.ServerMagazine.TryBegin(R, Hand,, true))
            && !Reloads.TryRecoveredMagazineEject(R, Hand)
            && !Reloads.TryConfiguredMagazineEject(R, Hand)
            && !Reloads.TryDualCylinder(R, Hand)
            && !Reloads.TryPairedMagazineReload(R, Hand)
            && !Reloads.TryBreakAction(R, Hand) && !Reloads.TrySlideRelease(R, Hand))))
    {
        // No hand free (Kvasir94, 2026-10-28, replacing the 10-22 magazine
        // drop): the button performs the complete automatic stock reload,
        // paid once, through the same explicit owner two carried guns use.
        // A gun with a hip reload never takes this fallback: if its hip
        // reload (offered above) cannot start yet, the press waits and the
        // next one retries. Pair members keep their paired authority fence.
        if (Reloads != None && Reloads.UsesPhysicalReload(R) && Reloads.NoFreeHand(R)
            && !Reloads.HasHipReload(R)
            && !class'VRInteractiveReload'.static.PairedAuthorityNeeded(R.Item)
            && !Reloads.bActive && Reloads.CylinderAuthorityGun == None
            && Reloads.TryAutomaticReload(R, Hand,, true)) return;
        // A busy/rejected physical path consumes this press. Ordinary
        // free-hand physical reloads still enter stock for their preflight.
        // An alt-only stock reload needs no physical off-hand; preserve the
        // active-session guards and let stock BeginFire choose its ammo slot.
        if (!(Reloads != None && Reloads.UsesPhysicalReload(R)
            && ((Reloads.HandBusy(1 - Hand) && !R.CanStartStockSecondaryReload()
                    && !Reloads.BusyShellStockReload(R))
                || Reloads.bActive || Reloads.CylinderAuthorityGun != None))
            && !TryStockPairedReload(R, Hand))
        {
            // The stock alt reload this admits must reach the stock body.
            if (Reloads != None && Reloads.Secondary != None && Reloads.UsesPhysicalReload(R)
                && Reloads.HandBusy(1 - Hand) && R.CanStartStockSecondaryReload())
                Reloads.Secondary.StockFallbackGun = R.Item;
            R.StartAction(2, Reloads != None && Reloads.HandBusy(1 - Hand));
            if (Reloads != None && Reloads.Secondary != None) Reloads.Secondary.StockFallbackGun = None;
            InputState[Hand].bReloadPulse = true;
        }
    }
}

// A deferred single tap re-enters the existing primary reload path. A second
// tap consumes the pending request before asking slot one to begin, so even a
// rejected secondary request cannot eject or reset the primary magazine.
function bool ResolveReloadTap(VRWeaponRuntime R, int Hand, bool bTap, bool bLower)
{
    local float Now;
    if (Reloads == None || Reloads.Secondary == None || !Reloads.Enabled()
        || R == None || !class'VRSecondaryReloadCatalog'.static.Supported(R.Item))
    { ClearReloadTap(Hand); return bTap; }
    Now = Bridge.WorldInfo.RealTimeSeconds;
    if (InputState[Hand].ReloadTapWeapon != None
        && (InputState[Hand].ReloadTapRuntime != R || InputState[Hand].ReloadTapWeapon != R.Item
            || !R.IsCurrent() || Inventory.GetHeldForHand(Hand) != R
            || (Bridge.NativeValidMask & Bridge.NativeGripActiveMask & (1 << Hand)) == 0
            || R.OwnershipRevision != InputState[Hand].ReloadTapOwnership
            || Bridge.NativeCalibrationEpoch != InputState[Hand].ReloadTapCalibration
            || Bridge.NativeRoomSpaceEpoch != InputState[Hand].ReloadTapRoomSpace))
        ClearReloadTap(Hand);
    // A held modifier/trigger or long press owns its own gesture.
    if (bLower && InputState[Hand].bLowerConsumed) ClearReloadTap(Hand);
    if (InputState[Hand].ReloadTapWeapon != None)
    {
        // The second press owns the decision once it begins in the window.
        // Its short release can follow the first tap's deadline without the
        // intervening held samples starting a primary reload.
        if (bLower && !InputState[Hand].bLowerWasDown && InputState[Hand].bLowerArmed
            && !InputState[Hand].bLowerConsumed && Now <= InputState[Hand].ReloadTapDeadline)
            InputState[Hand].bReloadSecondPress = true;
        if (bTap && (InputState[Hand].bReloadSecondPress || Now <= InputState[Hand].ReloadTapDeadline))
        {
            ClearReloadTap(Hand);
            if (!Reloads.TryAutomaticReload(R, Hand, true)
                && !Reloads.Secondary.TryBegin(R, Hand)) Reloads.Pulse(1 << Hand, 0.08, 0.01);
            return false;
        }
        if (InputState[Hand].bReloadSecondPress && !bLower)
        { ClearReloadTap(Hand); return false; }
        if (!InputState[Hand].bReloadSecondPress && Now >= InputState[Hand].ReloadTapDeadline)
        { ClearReloadTap(Hand); return true; }
    }
    if (bTap)
    {
        InputState[Hand].ReloadTapRuntime = R;
        InputState[Hand].ReloadTapWeapon = R.Item;
        InputState[Hand].ReloadTapOwnership = R.OwnershipRevision;
        InputState[Hand].ReloadTapCalibration = Bridge.NativeCalibrationEpoch;
        InputState[Hand].ReloadTapRoomSpace = Bridge.NativeRoomSpaceEpoch;
        InputState[Hand].ReloadTapDeadline = Now + RELOAD_DOUBLE_TAP_SECONDS;
    }
    return false;
}

// Stock paired fallbacks also use the authority fence: an issued physical
// transaction must never be bypassed by a later ordinary reload RPC.
function bool TryStockPairedReload(VRWeaponRuntime R, int Hand)
{
    local int Request;
    local VRWeaponPair Pair;
    if (R == None || !class'VRInteractiveReload'.static.PairedAuthorityNeeded(R.Item)) return false;
    if (InputState[Hand].StockReloadWeapon != None) return true;
    if (Reloads != None && Reloads.UsesPhysicalReload(R))
    {
        // Failed hip/authority admission never requests bStock. Only retire
        // an unowned, unpaid automatic stock entry; keep accepted physical
        // sessions and already credited ammunition with their current owner.
        if (!(Reloads.bActive && Reloads.Gun == R.Item) && !Reloads.DualCylinderOwns(R.Item)
            && Reloads.CylinderAuthorityGun != R.Item && Reloads.HandoffGun != R.Item
            && (Reloads.Mechanism == None || !Reloads.Mechanism.HoldsPose(R.Item))
            && (Reloads.Vampire == None || !Reloads.Vampire.HoldsPose(R.Item))
            && class'VRInteractiveReload'.static.MagazineReloading(R.Item)
            && R.Item.ReloadAmountLeft == R.Item.InitialReloadAmount)
        {
            R.Item.StopFire(class'KFWeapon'.const.RELOAD_FIREMODE);
            R.Item.ClearTimer('ReloadAmmoTimer'); R.Item.ClearTimer('ReloadStatusTimer');
            R.Item.AbortReload();
        }
        return true;
    }
    Pair = class'VRWeaponPair'.static.ForMember(R.Item);
    if (Pair == None || !Pair.IsMember(R.Item) || !ContextValid() || !Bridge.PairedReloadAvailable()
        || !R.IsCurrent() || R.PrimaryHand != Hand || Inventory.Registry.GetPrimary(Hand) != R
        || (Bridge.NativeValidMask & Bridge.NativeGripActiveMask & (1 << Hand)) == 0
        || (Reloads != None && (Reloads.DualCylinderOwns(R.Item) || Reloads.HoldsPose(R.Item)))) return true;
    Request = Bridge.PairedReloadBegin(R.Item, Hand, true, Reloads != None && Reloads.Realistic());
    if (Request <= 0) return true;
    R.Item.StopFire(0); R.Item.StopFire(1);
    InputState[Hand].StockReloadRuntime = R;
    InputState[Hand].StockReloadWeapon = R.Item;
    InputState[Hand].StockReloadOwnership = R.OwnershipRevision;
    InputState[Hand].StockReloadRequest = Request;
    InputState[Hand].StockReloadSession = 0;
    InputState[Hand].StockReloadCalibration = Bridge.NativeCalibrationEpoch;
    InputState[Hand].bStockReloadInteractive = Bridge.bInteractiveReloads;
    InputState[Hand].bStockReloadStarted = false;
    InputState[Hand].StockReloadDeadline = Bridge.WorldInfo.RealTimeSeconds + 5;
    return true;
}

function ClearStockPairedReload(int Hand, bool bCancel)
{
    local KFWeapon W;
    W = InputState[Hand].StockReloadWeapon;
    if (W != None) InputState[Hand].StockReloadFinishedWeapon = W;
    if (W != None && bCancel)
    {
        if (Bridge != None) Bridge.PairedReloadCancel(W, InputState[Hand].StockReloadRequest, InputState[Hand].StockReloadSession);
        if (!W.bDeleteMe && W.IsInState('Reloading')) W.AbortReload();
    }
    InputState[Hand].StockReloadWeapon = None;
    InputState[Hand].StockReloadRuntime = None;
    InputState[Hand].StockReloadRequest = 0;
    InputState[Hand].StockReloadSession = 0;
    InputState[Hand].bStockReloadStarted = false;
    InputState[Hand].StockReloadDeadline = 0;
}

function UpdateStockPairedReloads()
{
    local int Hand, Session, Ammo, Reserve;
    local byte Status;
    local KFWeapon W;
    local VRWeaponRuntime R;
    for (Hand = 0; Hand < 2; ++Hand)
    {
        W = InputState[Hand].StockReloadWeapon;
        R = InputState[Hand].StockReloadRuntime;
        if (W != None)
        {
            if (W.bDeleteMe || R == None || R.Item != W || !R.IsCurrent() || R.PrimaryHand != Hand
                || Inventory.Registry.GetPrimary(Hand) != R || R.OwnershipRevision != InputState[Hand].StockReloadOwnership
                || !ContextValid() || !Bridge.PairedReloadAvailable() || IsSelectorOpen(Hand)
                || Bridge.NativeCalibrationEpoch != InputState[Hand].StockReloadCalibration
                || Bridge.bInteractiveReloads != InputState[Hand].bStockReloadInteractive
                || (Bridge.NativeValidMask & Bridge.NativeGripActiveMask & (1 << Hand)) == 0
                || Bridge.WorldInfo.RealTimeSeconds >= InputState[Hand].StockReloadDeadline)
            { ClearStockPairedReload(Hand, true); continue; }
            Session = 0; Status = 0;
            if (Bridge.PairedReloadRead(W, InputState[Hand].StockReloadRequest, Session, Status, Ammo, Reserve))
            {
                InputState[Hand].StockReloadSession = Session;
                // Status and weapon ammo replicate independently. Keep the
                // fire gate until the authoritative magazine has arrived.
                if ((Status == 2 && W.AmmoCount[0] == Ammo) || Status == 3)
                { ClearStockPairedReload(Hand, Status == 3); continue; }
                if (Status == 4 && !InputState[Hand].bStockReloadStarted
                    && (class'VRWeaponRuntime'.static.StockIdle(W) || W.IsInState('Reloading')))
                {
                    InputState[Hand].bStockReloadStarted = true;
                    InputState[Hand].StockReloadDeadline = Bridge.WorldInfo.RealTimeSeconds + 50;
                    // The server already owns stock timers and ammo. This
                    // pulse starts only the matching local presentation.
                    if (class'VRWeaponRuntime'.static.StockIdle(W)) { R.StartAction(2); InputState[Hand].bReloadPulse = true; }
                }
            }
            continue;
        }
        // Automatic stock reloads need the same fence when no physical
        // mechanism owns this member. Never adopt an active physical pose.
        R = Inventory.Registry.GetPrimary(Hand);
        if (InputState[Hand].StockReloadFinishedWeapon != None
            && (InputState[Hand].StockReloadFinishedWeapon.bDeleteMe
                || !InputState[Hand].StockReloadFinishedWeapon.IsInState('Reloading')))
            InputState[Hand].StockReloadFinishedWeapon = None;
        if (R != None && R.IsCurrent() && class'VRInteractiveReload'.static.PairedAuthorityNeeded(R.Item)
            && R.Item != InputState[Hand].StockReloadFinishedWeapon
            && class'VRInteractiveReload'.static.MagazineReloading(R.Item)
            && (Reloads == None || (!Reloads.DualCylinderOwns(R.Item) && !Reloads.HoldsPose(R.Item))))
            TryStockPairedReload(R, Hand);
    }
}

// Deadbolt's authored forge is a button reload in either global setting. A
// tap during its single-shot interval cannot be a one-frame PendingFire: the
// ordinary pulse clears that before Active. Retain only explicit intent;
// stock InitializeReload/PerformReload remain the ammunition authority.
function bool QueueAuthoredReload(VRWeaponRuntime R, int Hand)
{
    if (R == None || R.Item == None || !R.Item.IsA('BreacherDeadbolt')
        || !R.IsCurrent() || R.PrimaryHand != Hand
        || !R.Item.IsInState('WeaponSingleFiring') || !R.Item.CanReload()) return false;
    if (InputState[Hand].AuthoredReloadWeapon != R.Item)
    {
        InputState[Hand].AuthoredReloadWeapon = R.Item;
        InputState[Hand].AuthoredReloadOwnership = R.OwnershipRevision;
        // World time follows stock's fire timer, including Zed Time.
        InputState[Hand].AuthoredReloadDeadline = Bridge.WorldInfo.TimeSeconds + 1.5;
    }
    return true;
}

function UpdateAuthoredReload(VRWeaponRuntime R, int Hand)
{
    local KFWeapon W;
    W = InputState[Hand].AuthoredReloadWeapon;
    if (W == None) return;
    if (W.bDeleteMe || R == None || R.Item != W || !R.IsCurrent() || R.PrimaryHand != Hand
        || R.OwnershipRevision != InputState[Hand].AuthoredReloadOwnership
        || Bridge.WorldInfo.TimeSeconds > InputState[Hand].AuthoredReloadDeadline
        || (!class'VRWeaponRuntime'.static.StockIdle(W) && !W.IsInState('WeaponSingleFiring')))
    { InputState[Hand].AuthoredReloadWeapon = None; return; }
    if (!class'VRWeaponRuntime'.static.StockIdle(W)) return;
    InputState[Hand].AuthoredReloadWeapon = None;
    if (!R.CanStartReload()) return;
    CancelSprint();
    R.StartAction(class'KFWeapon'.const.RELOAD_FIREMODE);
    W.StopFire(class'KFWeapon'.const.RELOAD_FIREMODE);
}

// Legacy tracked tools receive an item-local presentation context and action
// intent. Physical carry grip is restored immediately; it never becomes a
// continuously held secondary action merely because the player carries a tool.
function UpdateTrackedItem(VRWeaponRuntime R, int Hand, bool Trigger, bool Reload)
{
    local VRHandsBridge P;
    local bool SavedGrip, SavedGripArmed, SavedTrigger, SavedTriggerArmed;
    local int SavedTriggerMask, SavedButtons, SavedPrevious;
    P = R.Presenter;
    SavedGrip = P.Hands[Hand].bGrip;
    SavedGripArmed = P.Hands[Hand].bGripArmed;
    SavedTrigger = P.Hands[Hand].bTrigger;
    SavedTriggerArmed = P.Hands[Hand].bTriggerArmed;
    SavedTriggerMask = P.NativeTriggerMask;
    SavedButtons = P.NativeButtonMask;
    SavedPrevious = P.PreviousButtons;
    P.Hands[Hand].bGrip = Trigger && FireMode[Hand] == 1;
    P.Hands[Hand].bGripArmed = Bridge.Hands[Hand].bTriggerArmed;
    P.Hands[Hand].bTriggerArmed = Bridge.Hands[Hand].bTriggerArmed;
    P.NativeTriggerMask = (Trigger && FireMode[Hand] == 0) ? (1 << Hand) : 0;
    P.NativeButtonMask = Reload ? 1 : 0;
    P.PreviousButtons = PreviousToolButtons[Hand];
    VRTrackedWeapon(R.Item).UpdateTrackedInput(P);
    PreviousToolButtons[Hand] = Reload ? 1 : 0;
    P.Hands[Hand].bGrip = SavedGrip;
    P.Hands[Hand].bGripArmed = SavedGripArmed;
    P.Hands[Hand].bTrigger = SavedTrigger;
    P.Hands[Hand].bTriggerArmed = SavedTriggerArmed;
    P.NativeTriggerMask = SavedTriggerMask;
    P.NativeButtonMask = SavedButtons;
    P.PreviousButtons = SavedPrevious;
}

// Actor/material/texture creation is confined to the input game tick. The
// native late-placement callback may only position already-created surfaces.
function EnsureSelectors()
{
    local int Hand;
    for (Hand = 0; Hand < 2; ++Hand)
    {
        if (ContextValid() && InputState[Hand].bSelectorOpen && Selectors[Hand] == None
            && !InputState[Hand].bSelectorInitAttempted && (Bridge.NativeValidMask & (1 << Hand)) != 0)
        {
            InputState[Hand].bSelectorInitAttempted = true;
            Selectors[Hand] = Bridge.Spawn(class'VRHandSelector', Bridge);
            if (Selectors[Hand] != None && !Selectors[Hand].InitializeSelector(self, Hand))
            {
                Selectors[Hand].Destroy();
                Selectors[Hand] = None;
            }
        }
    }
}

function UpdateEmptyInteraction()
{
    local int Hand, WantedMask;
    local bool bWanted;
    for (Hand = 0; Hand < 2; ++Hand)
        if (!IsSelectorOpen(0) && !IsSelectorOpen(1) && !HandCarrying(Hand)
            && !Inventory.IsTransferPending(Hand) && Inventory.Registry.GetPrimary(Hand) == None
            && Inventory.Registry.GetSupport(Hand) == None && Bridge.Hands[Hand].bTriggerArmed
            && (Reloads == None || !Reloads.OwnsHand(Hand))
            && (Bridge.NativeValidMask & Bridge.NativeTriggerActiveMask & Bridge.NativeTriggerMask & (1 << Hand)) != 0
            // A clenched fist's trigger charges a punch. It is not a use
            // press, whose stock hold also auto-buys at the trader and welds.
            // The same clench test as the charge, analog squeeze included, or
            // a partial squeeze would both charge and press use.
            && (Inventory.FistCharge == None || !Inventory.FistCharge.IsFistClosed(Hand)))
            WantedMask = WantedMask | (1 << Hand);
    bWanted = WantedMask != 0;
    if (bWanted != bInteracting && KFPlayerInput(Bridge.PC.PlayerInput) != None)
    {
        if (bWanted) KFPlayerInput(Bridge.PC.PlayerInput).Interact();
        else if ((Bridge.NativeValidMask & Bridge.NativeTriggerActiveMask & InteractHands) == InteractHands
            && (Bridge.NativeTriggerMask & InteractHands) == 0)
            KFPlayerInput(Bridge.PC.PlayerInput).InteractRelease();
        else Bridge.WorldInfo.TimerHelper.ClearTimer('InteractTimer', Bridge.PC.PlayerInput);
    }
    InteractHands = bWanted ? (InteractHands | WantedMask) : 0;
    bInteracting = bWanted;
}

// This method contains presentation only and may also run at late placement.
function PlaceSelectors()
{
    local int Hand;
    for (Hand = 0; Hand < 2; ++Hand)
    {
        if (Selectors[Hand] == None) continue;
        // A closed wheel keeps placing itself while it collapses into the hand.
        if (!ContextValid() || (Bridge.NativeValidMask & (1 << Hand)) == 0
            || (!InputState[Hand].bSelectorOpen && !Selectors[Hand].Collapsing()))
            Selectors[Hand].HideSelector();
        else Selectors[Hand].PlaceSelector();
    }
}

function DestroySelectors()
{
    local int Hand;
    Cancel();
    for (Hand = 0; Hand < 2; ++Hand)
    {
        if (Selectors[Hand] != None) Selectors[Hand].Destroy();
        Selectors[Hand] = None;
        LastWeapon[Hand] = None;
    }
    if (Teleport != None) { Teleport.Shutdown(); Teleport = None; }
    if (Wallet != None) { Wallet.Shutdown(); Wallet = None; }
    if (Deployables != None) { Deployables.Shutdown(); Deployables = None; }
    Brawler = None;
    if (Welding != None) { Welding.Shutdown(); Welding = None; }
    if (Reloads != None) { Reloads.Shutdown(); Reloads = None; }
    if (Pouch != None) { Pouch.Shutdown(); Pouch = None; }
    Inventory = None;
    Bridge = None;
    bInitialized = false;
}

defaultproperties
{
    LateGrabWindow=0.45
    LateGrabMaxSpeed=180
    FlickEjectSpeed=10.0
    ChestBarThickness=0.6
    KnockDwell=0.05
    // A chest knock may slide along the surface at most 2.5 times as fast as
    // it presses into it (68 degrees off the surface's normal): the chest is
    // seldom touched by accident, and a slap that sweeps down it still counts.
    ChestSlideRatio=1.6
    DispatchSpacing=0.06
    ChestApproach=2.0
    ChestPeakHold=0.2
    ChestSpeedScale=1.5
    ChestJudgeWindow=0.15
    // The chest: a curve 20 UU in radius whose front is 10 UU ahead of the
    // body pivot (the chest rack's surface), 34 UU across and 28 UU tall.
    ChestRadius=20
    ChestFront=10
    ChestHalfArc=17
    ChestHalfHeight=14
    ChestInside=10
    HipHalfWidth=12
    HipHalfHeight=16
    HipInside=12
    // The hip just ahead of the side seam, a hand's width.
    HipOffset=(X=0,Y=22,Z=-68)
    ThighAxis=(X=0,Y=10,Z=0)
    EjectCooldown=1.0
}
