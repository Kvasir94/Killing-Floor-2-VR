// A deliberate body/other-gun contact works the same mechanism regardless
// of which reload owner seated its ammunition. Never owns ammo or payment.
class VRBodyReloadAction extends Object;

var VRWeaponRuntime Runtime;
var VRWeaponRuntime ContactRuntime;
var VRReloadMotionGuard Motion;
var VRReloadMotionGuard RelativeMotion;
var int Revision, Calibration, RoomEpoch, ContactKind, ContactRevision, DragContact;
var bool bArmed, bDragging, bRear;
// Set by the caller while it draws the slide at Progress() (#159).
var bool bProgressShown;
var vector DragStart, LastDrag, DragAxis;
var float ContactAt, DragProgress;
// A rub, not one clean stroke: travel along the bore either way is banked
// in steps of RubStep, each made within RubWindow (slower drift is dropped),
// and a contact lost for up to ContactGrace keeps what was banked. Tracking
// jitter stays below a step and never adds up; a tracking jump restarts the
// step instead of cancelling the rub.
var float StrokeBase, StrokeAt, Banked, LastContactAt, MaxPush;
var bool bResume;
var float ContactGrace, RubStep, RubWindow, RackStroke, RearAt, RearHold;
// Arming (2026-12-01 log: every Deagle rack finished 0.14-0.90 s after the
// seat, the guns often touching on the seat frame): any contact arms only
// after every contact has been clear for ArmClear and ArmDelay has passed
// since ReadyAt, when the action became ready (Update called again after a
// gap). A stroke must cover RackStroke within StrokeWindow of its start.
var float ReadyAt, LastUpdateAt, ClearSince, StrokeStart, LatchOffSince;
var float ArmClear, ArmDelay, StrokeWindow, MinContact, LatchClear, LatchHold;
var string LastTrace;

// Centre of the chest contact surface in world space (the LocalPoint test in
// Update): 10 UU in front of the body pivot, at VRChestGrenade's chest height.
static function vector ChestCentre(VRHandsBridge B)
{
    local vector Offset;
    Offset.X = 10; Offset.Z = -(38 - B.BodyNeckLength);
    return B.BodyPivot() + QuatRotateVector(QuatFromRotator(B.BodyYaw()), Offset);
}

// Logs each change of what the body rack is waiting on, so a rack that
// never completes names its gate (#114).
function Trace(VRWeaponRuntime R, string Why)
{
    if (Why == LastTrace) return;
    LastTrace = Why;
    `log("KF2VR_BODY_RACK weapon=" $ ((R != None && R.Item != None) ? string(R.Item.Class) : "None") @ Why);
}

// How far a slide or bolt has been racked, 0 at rest to 1 at the rear stop,
// so the part can follow the drag instead of snapping (R35, #159).
function float Progress()
{
    if (bRear) return 1.0;
    return bDragging ? DragProgress : 0.0;
}

function Reset()
{
    Runtime = None; ContactRuntime = None; bArmed = false; bDragging = false; bRear = false; ContactKind = 0; DragContact = 0;
    DragProgress = 0; StrokeBase = 0; StrokeAt = 0; Banked = 0; MaxPush = 0; bResume = false;
    ClearSince = 0; StrokeStart = 0; LatchOffSince = 0;
    if (Motion != None) Motion.Reset();
    if (RelativeMotion != None) RelativeMotion.Reset();
}

// The other gun's frame for contact: its profile root and real bore, as the
// racked gun's own axis below (RW_Weapon's X is not the bore on every rig).
static function GunFrame(VRWeaponRuntime G, out vector Root, out quat Q, out vector Axis)
{
    local vector Bore;
    local name Bone;
    Bone = 'RW_Weapon'; Bore = vect(1,0,0);
    if (G.Presenter != None && G.Presenter.ActiveProfile >= 0
        && G.Presenter.ActiveProfile < G.Presenter.WeaponProfiles.Length)
    {
        Bore = vector(G.Presenter.WeaponProfiles[G.Presenter.ActiveProfile].BoreRotation);
        if (G.Item.MySkelMesh.MatchRefBone(G.Presenter.WeaponProfiles[G.Presenter.ActiveProfile].RootBone) >= 0)
            Bone = G.Presenter.WeaponProfiles[G.Presenter.ActiveProfile].RootBone;
    }
    Root = G.Item.MySkelMesh.GetBoneLocation(Bone);
    Q = G.Item.MySkelMesh.GetBoneQuaternion(Bone);
    Axis = Normal(QuatRotateVector(Q, Bore));
}

// Kind: 0 spring-return slide, 1 open bolt, 2 cylinder closure.
// Result: 0 waiting, 1 rear stop held, 2 completed, -1 cancelled motion.
function int Update(VRInteractiveReload Owner, VRWeaponRuntime R, vector Point, int Kind)
{
    local VRHandsBridge B;
    local VRMechanismHaptics H;
    local VRWeaponRuntime Other;
    local vector Pivot, LocalPoint, Root, DragPoint, Axis, Bore, OtherAxis;
    local float ChestHeight, ChestDepth, ChestWidth, ChestHalfHeight, Reach, S, Total;
    local bool bSticky, bChest;
    local quat Q, MyQ;
    local vector MyRoot, MyAxis;
    local name ActionRoot;
    local int Hand, Contact, Mask, I;
    local bool Touching;
    local float Step;
    B = Owner.Bridge;
    // Called every frame while the action is ready: a gap means it has just
    // become ready (the magazine seated or the cylinder filled).
    if (Owner.Now() - LastUpdateAt > 0.25) ReadyAt = Owner.Now();
    LastUpdateAt = Owner.Now();
    if (R == None || !R.IsCurrent() || !Owner.InputOwner.ContextValid()
        || R.Item.MySkelMesh == None || R.Item.MySkelMesh.MatchRefBone('RW_Weapon') < 0)
    { Trace(R, "gate=runtime"); Reset(); return -1; }
    Hand = R.PrimaryHand >= 0 ? R.PrimaryHand : R.SupportHand;
    if (Hand < 0 || Hand > 1 || Owner.InputOwner.Inventory.GetHeldForHand(Hand) != R)
    { Trace(R, "gate=hand"); Reset(); return -1; }
    if ((B.NativeValidMask & B.NativeGripActiveMask & (1 << Hand)) == 0)
    { Trace(R, "gate=tracking"); Reset(); return -1; }
    Pivot = B.BodyPivot();
    LocalPoint = QuatRotateVector(QuatInvert(QuatFromRotator(B.BodyYaw())), Point - Pivot);
    if (Motion == None) { Motion = new(self) class'VRReloadMotionGuard'; Motion.SpeedLimit = 1000; Motion.PositionSlack = 3; }
    if (Runtime != R || Revision != R.OwnershipRevision || Calibration != B.NativeCalibrationEpoch
        || RoomEpoch != B.NativeRoomSpaceEpoch || !Motion.bReady)
    {
        Reset(); Runtime = R; Revision = R.OwnershipRevision;
        Calibration = B.NativeCalibrationEpoch; RoomEpoch = B.NativeRoomSpaceEpoch;
        if (!Motion.Begin(LocalPoint, Owner.Now())) { Trace(R, "gate=motion-begin"); Reset(); return -1; }
    }
    // A tracking jump or a very fast swing: the stroke restarts from here, so
    // the jump adds no travel, but the rub and its arming survive.
    else if (!Motion.Check(LocalPoint, Owner.Now()))
    {
        Trace(R, "gate=motion");
        if (!Motion.Begin(LocalPoint, Owner.Now())) { Reset(); return -1; }
        // The other gun or a palm is judged in its own frame below.
        if (bDragging && DragContact != 2 && DragContact != 3) bResume = true;
    }
    Contact = 0;
    // The front upper chest is a surface, not the old head-to-waist column.
    // Keep a slightly wider release boundary to avoid contact chatter.
    // Match VRChestGrenade.ChestOrigin: 38 UU below a level head,
    // using the calibrated neck pivot when the player looks down.
    ChestHeight = -(38 - B.BodyNeckLength);
    ChestDepth = ((bDragging && DragContact == 1) || (bRear && ContactKind == 1)) ? 7 : 5;
    ChestWidth = ChestDepth == 7 ? 18 : 16;
    ChestHalfHeight = ChestDepth == 7 ? 14 : 12;
    // The chest is a surface the gun cannot pass: anything from inside it to
    // ChestDepth in front touches, so pressing in never loses the contact.
    bChest = LocalPoint.X <= 10 + ChestDepth && LocalPoint.X >= -10 && Abs(LocalPoint.Y) <= ChestWidth
        && Abs(LocalPoint.Z - ChestHeight) <= ChestHalfHeight;
    // The chest knock that dropped the magazine leaves the gun on the chest:
    // it must come clearly off the knock zone (LatchClear) and stay off for
    // LatchHold after the seat before the chest can rack it.
    if (Owner.InputOwner.KnockRackLatch[Hand] != 0)
    {
        if (Owner.InputOwner.GunChestGap(R, Hand) > LatchClear)
        {
            if (LatchOffSince <= 0) LatchOffSince = Owner.Now();
            else if (Owner.Now() - LatchOffSince >= LatchHold)
            {
                Owner.InputOwner.KnockRackLatch[Hand] = 0;
                `log("KF2VR_BODY_RACK weapon=" $ R.Item.Class @ "chest-latch-cleared since-ready=" $ (Owner.Now() - ReadyAt));
            }
        }
        else LatchOffSince = 0;
        if (Owner.InputOwner.KnockRackLatch[Hand] != 0) bChest = false;
    }
    if (bChest) Contact = 1;
    // Either hip, as the chest: an upright face on the outer thigh
    // (VRDualHandInput.HipRackGap, contact 4).
    else
    {
        Reach = ((bDragging && DragContact == 4) || (bRear && ContactKind == 4)) ? 3.0 : 0.0;
        S = FMin(Owner.InputOwner.HipRackGap(R, Point, Hand, 0, Reach),
            Owner.InputOwner.HipRackGap(R, Point, Hand, 1, Reach));
        if (S <= Reach) Contact = 4;
    }
    Other = Owner.InputOwner.Inventory.GetHeldForHand(1-Hand);
    // A contact under way keeps a wider reach, so a rub cannot chatter off it.
    bSticky = bDragging || bRear;
    if ((B.NativeValidMask & B.NativeGripActiveMask & (1 << (1-Hand))) != 0)
    {
        if (Other != None && Other.IsCurrent() && Other.Item != R.Item && Other.Item.MySkelMesh != None
            && Other.Item.MySkelMesh.MatchRefBone('RW_Weapon') >= 0)
        {
            // The other gun, or the hand holding it (it moves with the gun).
            GunFrame(Other, Root, Q, OtherAxis);
            // Its own reach, wide by default; a rub under way keeps 3 more.
            Reach = class'VRHandsBridge'.static.KnockValue(B.RackReach, 10) + ((bSticky && DragContact == 2) ? 3.0 : 0.0);
            if (class'VRCylinderSession'.static.SegmentDistance(Point, Root - OtherAxis * 4, Root + OtherAxis * 20) <= Reach
                || VSize(B.PalmPosition(1-Hand) - Point) <= Reach - 1) Contact = 2;
            // Slide tops rubbed together, sights to sights: the two bores lie
            // side by side, parallel or opposed, anywhere along their length.
            else
            {
                GunFrame(R, MyRoot, MyQ, MyAxis);
                if (Abs(MyAxis dot OtherAxis) > 0.8)
                    for (I = 0; I <= 24 && Contact != 2; I += 8)
                        if (class'VRCylinderSession'.static.SegmentDistance(MyRoot + MyAxis * I,
                            Root - OtherAxis * 4, Root + OtherAxis * 20) <= Reach - 2) Contact = 2;
            }
        }
        else if (!Owner.HandBusy(1-Hand) && VSize(B.PalmPosition(1-Hand) - Point)
            <= class'VRHandsBridge'.static.KnockValue(B.RackReach, 10) + ((bSticky && DragContact == 3) ? 3.0 : 0.0))
        {
            Contact = 3;
            Root = B.PalmPosition(1-Hand);
            Q = QuatFromRotator(1-Hand == 0 ? B.LeftRotation : B.RightRotation);
        }
    }
    Trace(R, "contact=" $ Contact @ "kind=" $ Kind @ "armed=" $ bArmed @ "rear=" $ bRear);
    H = class'VRMechanismHaptics'.static.ForBridge(B);
    // Two hands rubbing guns together move fast against each other and turn
    // the contacted frame: a wide limit, and a jump only restarts the stroke.
    if (RelativeMotion == None)
    {
        RelativeMotion = new(self) class'VRReloadMotionGuard';
        RelativeMotion.SpeedLimit = 2000; RelativeMotion.PositionSlack = 4;
    }
    if (Contact == 2 || Contact == 3)
    {
        DragPoint = QuatRotateVector(QuatInvert(Q), Point - Root);
        if (RelativeMotion.bReady)
        {
            if (!RelativeMotion.Check(DragPoint, Owner.Now()))
            {
                Trace(R, "gate=relative-motion");
                RelativeMotion.Begin(DragPoint, Owner.Now());
                if (bDragging) bResume = true;
            }
        }
        else RelativeMotion.Begin(DragPoint, Owner.Now());
    }
    else RelativeMotion.Reset();
    Mask = (Contact == 2 || Contact == 3) ? 3 : (1 << Hand);
    if (bRear)
    {
        if (ContactKind == 2 && (Other != ContactRuntime || Other == None || Other.OwnershipRevision != ContactRevision
            || (B.NativeValidMask & B.NativeGripActiveMask & (1 << (1-Hand))) == 0))
        { Reset(); return -1; }
        if (ContactKind == 3 && (Owner.HandBusy(1-Hand)
            || (B.NativeValidMask & B.NativeGripActiveMask & (1 << (1-Hand))) == 0))
        { Reset(); return -1; }
        // Arcade return: the spring sends it home a moment after the rear
        // stop, whether or not the contact has been pulled clear.
        Touching = Contact == ContactKind && Owner.Now() - RearAt < RearHold;
        if (Touching)
        {
            if (H != None) H.Spring(1 << Hand, ContactKind == 1);
            return 0;
        }
        // Home: the Ready signature (snap, long buzz), in both hands when the
        // other gun or palm racked it.
        if (H != None) H.Play(ContactKind == 1 ? class'VRMechanismHaptics'.const.ChestSlideForward
            : class'VRMechanismHaptics'.const.SlideForward, ContactKind == 1 ? (1 << Hand) : 3);
        Reset(); return 2;
    }
    if (Contact == 0)
    {
        // Armed once every contact has been clear for ArmClear, and not
        // before ArmDelay after the action became ready.
        if (!bArmed)
        {
            if (ClearSince <= 0) ClearSince = Owner.Now();
            if (Owner.Now() - ClearSince >= ArmClear && Owner.Now() - ReadyAt >= ArmDelay)
            {
                bArmed = true;
                `log("KF2VR_BODY_RACK weapon=" $ R.Item.Class @ "armed kind=" $ Kind
                    @ "since-ready=" $ (Owner.Now() - ReadyAt) @ "clear=" $ (Owner.Now() - ClearSince));
            }
        }
        // A rub lifts off between strokes: keep what it banked for a moment.
        if (bDragging && Owner.Now() - LastContactAt <= ContactGrace) { bResume = true; return 0; }
        bDragging = false; DragProgress = 0; Banked = 0; StrokeBase = 0; StrokeAt = 0; MaxPush = 0; bResume = false;
        return 0;
    }
    // Every contact must be reached after the action is ready and every
    // contact has been clear a moment (a gun resting on the chest, hip or the
    // other gun when the magazine seats racks nothing until parted). A
    // cylinder never closes on a graze while rounds go in.
    if (!bArmed) { ClearSince = 0; return 0; }
    LastContactAt = Owner.Now();
    if (Kind == 2)
    {
        // A cylinder closes on a deliberate push into the chest, the other gun
        // or the free palm, never on a graze while rounds go in at the hip
        // (#108). Moving both guns together is no push (relative frame).
        DragPoint = (Contact == 1 || Contact == 4) ? LocalPoint : QuatRotateVector(QuatInvert(Q), Point - Root);
        if (!bDragging || DragContact != Contact || (Contact == 2
            && (ContactRuntime != Other || ContactRevision != Other.OwnershipRevision)))
        {
            bDragging = true; DragContact = Contact; DragStart = DragPoint; ContactAt = Owner.Now();
            MaxPush = 0; bResume = false;
            ContactRuntime = Contact == 2 ? Other : None;
            if (Other != None) ContactRevision = Other.OwnershipRevision;
            return 0;
        }
        // A short knock counts: the deepest push of this contact and of any
        // that follows within ContactGrace, each measured from where it
        // touched (a tracking jump pushes nothing).
        if (bResume) DragStart = DragPoint;
        bResume = false;
        MaxPush = FMax(MaxPush, VSize(DragPoint - DragStart));
        if (Owner.Now() - ContactAt < 0.05 || MaxPush < 4) return 0;
        if (H != None) H.Play(class'VRMechanismHaptics'.const.CylinderClose, Mask);
        Reset(); return 2;
    }
    if (Contact >= 1 && Contact <= 4)
    {
        // Measure against the contacted gun or free palm: moving both
        // hands together is not a rack. A mere tap cannot charge a slide.
        DragPoint = (Contact == 1 || Contact == 4) ? LocalPoint : QuatRotateVector(QuatInvert(Q), Point - Root);
        if (!bDragging || DragContact != Contact || (Contact == 2
            && (ContactRuntime != Other || ContactRevision != Other.OwnershipRevision)))
        {
            bDragging = true; DragContact = Contact; DragStart = DragPoint; LastDrag = DragPoint;
            ContactAt = Owner.Now(); DragProgress = 0; Banked = 0; StrokeBase = 0; StrokeAt = Owner.Now(); bResume = false;
            StrokeStart = Owner.Now();
            // The receiver moves forward while the contacted slide stays put.
            // Sideways waving or moving both guns together cannot rack it.
            Bore = vect(1,0,0); ActionRoot = 'RW_Weapon';
            if (R.Presenter != None && R.Presenter.ActiveProfile >= 0
                && R.Presenter.ActiveProfile < R.Presenter.WeaponProfiles.Length)
            {
                Bore = vector(R.Presenter.WeaponProfiles[R.Presenter.ActiveProfile].BoreRotation);
                if (R.Item.MySkelMesh.MatchRefBone(R.Presenter.WeaponProfiles[R.Presenter.ActiveProfile].RootBone) >= 0)
                    ActionRoot = R.Presenter.WeaponProfiles[R.Presenter.ActiveProfile].RootBone;
            }
            Axis = QuatRotateVector(R.Item.MySkelMesh.GetBoneQuaternion(ActionRoot), Bore);
            DragAxis = QuatRotateVector(QuatInvert((Contact == 1 || Contact == 4) ? QuatFromRotator(B.BodyYaw()) : Q), Axis);
            ContactRuntime = Contact == 2 ? Other : None;
            if (Other != None) ContactRevision = Other.OwnershipRevision;
            if (H != None) H.Play(class'VRMechanismHaptics'.const.Contact, Mask);
            B.QueueHandHaptic(Mask, 0.70, 0.040);
            return 0;
        }
        // RackStroke of travel along the bore, either way, reaches the rear
        // stop: one stroke or a back-and-forth rub. The slide follows and
        // never runs back while held.
        S = (DragPoint - DragStart) dot DragAxis;
        if (bResume)
        {
            // Back on the contact after lifting off, or past a tracking jump:
            // a new step starts here, whatever the jump in between.
            StrokeBase = S; StrokeAt = Owner.Now(); bResume = false; LastDrag = DragPoint;
        }
        // A stroke not finished within StrokeWindow starts over from here:
        // slow drift against the contact never adds up to a rack.
        if (Owner.Now() - StrokeStart > StrokeWindow)
        {
            Banked = 0; DragProgress = 0; StrokeBase = S; StrokeAt = Owner.Now(); StrokeStart = Owner.Now();
        }
        Step = Abs(S - StrokeBase);
        if (Step >= RubStep) { Banked += Step; StrokeBase = S; StrokeAt = Owner.Now(); }
        else if (Owner.Now() - StrokeAt > RubWindow) { StrokeBase = S; StrokeAt = Owner.Now(); }
        Total = Banked + Abs(S - StrokeBase);
        DragProgress = FMax(DragProgress, FClamp(Total / RackStroke, 0, 1));
        if (VSize(DragPoint - LastDrag) >= 0.35)
        {
            if (H != None) H.Drag(Mask, Contact == 1 ? DragProgress : -1.0);
            // A rasp that grows toward the rear stop.
            B.QueueHandHaptic(Mask, 0.25 + 0.45 * DragProgress, 0.015);
            LastDrag = DragPoint;
        }
        if (Owner.Now() - ContactAt < MinContact || Total < RackStroke) return 0;
        `log("KF2VR_BODY_RACK weapon=" $ R.Item.Class @ "rear contact=" $ Contact @ "kind=" $ Kind
            @ "since-ready=" $ (Owner.Now() - ReadyAt) @ "contact-time=" $ (Owner.Now() - ContactAt)
            @ "stroke-time=" $ (Owner.Now() - StrokeStart) @ "travel=" $ Total);
    }
    // Open bolts stay on their sear, cocked and ready; closed bolts need the
    // return stroke.
    if (Kind == 1)
    {
        if (H != None) H.Play(class'VRMechanismHaptics'.const.Ready, Mask);
        Reset(); return 2;
    }
    if (H != None) H.Play(Contact == 1 ? class'VRMechanismHaptics'.const.ChestSlideRear
        : class'VRMechanismHaptics'.const.SlideRear, Mask);
    B.QueueHandHaptic(Mask, 1.0, 0.07);
    bRear = true; RearAt = Owner.Now(); ContactKind = Contact; ContactRuntime = Contact == 2 ? Other : None;
    return 1;
}

defaultproperties
{
    ContactGrace=0.3
    RubStep=2.0
    RubWindow=0.3
    RackStroke=6.0
    RearHold=0.08
    ArmClear=0.15
    ArmDelay=0.3
    StrokeWindow=0.4
    MinContact=0.10
    LatchClear=12
    LatchHold=0.2
}
