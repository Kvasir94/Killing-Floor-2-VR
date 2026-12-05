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
// Arming: nothing counts until ArmDelay after ReadyAt, when the action became
// ready (Update called again after a gap). A contact kind touching before or
// at that moment (the guns touching on the seat frame racked at once before)
// is blocked in BlockMask (bit 1 << kind) until it has been apart, past its
// reach + SeparateGap, for SeparateHold; any other contact counts at once.
// (2026-12-01 log: a global all-clear rule ignored 30 touches before arming,
// arming took up to 7 s with the guns resting within reach.)
// A stroke must cover RackStroke (HipStroke on the hip) within StrokeWindow
// of its start, in contact for MinContact (HipContact on the hip).
var float ReadyAt, LastUpdateAt, StrokeStart, LatchOffSince;
var float ArmDelay, StrokeWindow, MinContact, LatchClear, LatchHold;
var float SeparateGap, SeparateHold, HipStroke, HipContact;
// How near the other gun or the free palm must come to the slide.
var float GunRackReach, PalmRackReach;
var int BlockMask;
var float GapSince[5];
// Deepest travel of the drag under way, logged when it ends without a rack.
var float PeakTravel;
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

// A slide drag that ended without reaching the rear stop: its contact and
// deepest travel, so a too-short stroke threshold can be read off the log.
function StrokeLost(VRWeaponRuntime R, int Kind)
{
    if (Kind == 2 || PeakTravel < 1) return;
    `log("KF2VR_BODY_RACK weapon=" $ R.Item.Class @ "stroke-lost contact=" $ DragContact @ "kind=" $ Kind
        @ "travel=" $ PeakTravel @ "contact-time=" $ (LastContactAt - ContactAt));
    PeakTravel = 0;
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
    local int I;
    Runtime = None; ContactRuntime = None; bArmed = false; bDragging = false; bRear = false; ContactKind = 0; DragContact = 0;
    DragProgress = 0; StrokeBase = 0; StrokeAt = 0; Banked = 0; MaxPush = 0; bResume = false;
    StrokeStart = 0; LatchOffSince = 0; BlockMask = 0; PeakTravel = 0;
    for (I = 0; I < 5; ++I) GapSince[I] = 0;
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
    local float Step, D, Need;
    local int TouchMask, NearMask;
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
    if (bChest) { Contact = 1; TouchMask = TouchMask | 2; }
    // The chest box grown by SeparateGap: closer than this is not apart.
    if (Owner.InputOwner.KnockRackLatch[Hand] == 0 && LocalPoint.X <= 10 + ChestDepth + SeparateGap
        && LocalPoint.X >= -10 && Abs(LocalPoint.Y) <= ChestWidth + SeparateGap
        && Abs(LocalPoint.Z - ChestHeight) <= ChestHalfHeight + SeparateGap) NearMask = NearMask | 2;
    // Either hip, as the chest: an upright face on the outer thigh
    // (VRDualHandInput.HipRackGap, contact 4). The chest takes precedence.
    Reach = ((bDragging && DragContact == 4) || (bRear && ContactKind == 4)) ? 3.0 : 0.0;
    S = FMin(Owner.InputOwner.HipRackGap(R, Point, Hand, 0, Reach),
        Owner.InputOwner.HipRackGap(R, Point, Hand, 1, Reach));
    if (S <= Reach) { TouchMask = TouchMask | 16; if (!bChest) Contact = 4; }
    if (S <= Reach + SeparateGap) NearMask = NearMask | 16;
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
            // GunRackReach (10 kept two guns held together within reach); a
            // rub under way keeps 3 more.
            Reach = GunRackReach + ((bSticky && DragContact == 2) ? 3.0 : 0.0);
            D = FMin(class'VRCylinderSession'.static.SegmentDistance(Point, Root - OtherAxis * 4, Root + OtherAxis * 20),
                VSize(B.PalmPosition(1-Hand) - Point) + 1);
            // Slide tops rubbed together, sights to sights: the two bores lie
            // side by side, parallel or opposed, anywhere along their length.
            GunFrame(R, MyRoot, MyQ, MyAxis);
            if (Abs(MyAxis dot OtherAxis) > 0.8)
                for (I = 0; I <= 24; I += 8)
                    D = FMin(D, class'VRCylinderSession'.static.SegmentDistance(MyRoot + MyAxis * I,
                        Root - OtherAxis * 4, Root + OtherAxis * 20) + 2);
            if (D <= Reach) { Contact = 2; TouchMask = TouchMask | 4; }
            if (D <= Reach + SeparateGap) NearMask = NearMask | 4;
        }
        // The free palm (a hand holding nothing) on the slide.
        else if (!Owner.HandBusy(1-Hand))
        {
            Reach = PalmRackReach + ((bSticky && DragContact == 3) ? 3.0 : 0.0);
            D = VSize(B.PalmPosition(1-Hand) - Point);
            if (D <= Reach + SeparateGap) NearMask = NearMask | 8;
            if (D <= Reach)
            {
                Contact = 3; TouchMask = TouchMask | 8;
                Root = B.PalmPosition(1-Hand);
                Q = QuatFromRotator(1-Hand == 0 ? B.LeftRotation : B.RightRotation);
            }
        }
    }
    // Arming. Until ArmDelay has passed, every kind touching is blocked; the
    // frame it arms blocks what touches then too (also after a Reset).
    if (!bArmed)
    {
        BlockMask = BlockMask | TouchMask;
        if (Owner.Now() - ReadyAt >= ArmDelay)
        {
            bArmed = true;
            `log("KF2VR_BODY_RACK weapon=" $ R.Item.Class @ "armed kind=" $ Kind
                @ "since-ready=" $ (Owner.Now() - ReadyAt) @ "blocked=" $ BlockMask);
        }
    }
    // A blocked kind is freed once apart for SeparateHold.
    for (I = 1; I <= 4; ++I)
    {
        if ((BlockMask & (1 << I)) == 0) continue;
        if ((NearMask & (1 << I)) != 0) { GapSince[I] = 0; continue; }
        if (GapSince[I] <= 0) GapSince[I] = Owner.Now();
        else if (Owner.Now() - GapSince[I] >= SeparateHold)
        {
            BlockMask = BlockMask & ~(1 << I); GapSince[I] = 0;
            `log("KF2VR_BODY_RACK weapon=" $ R.Item.Class @ "unblocked contact=" $ I
                @ "since-ready=" $ (Owner.Now() - ReadyAt));
        }
    }
    // A blocked contact gives way to another one touching that is free.
    if (Contact != 0 && (BlockMask & (1 << Contact)) != 0)
    {
        if ((TouchMask & 2) != 0 && (BlockMask & 2) == 0) Contact = 1;
        else if ((TouchMask & 16) != 0 && (BlockMask & 16) == 0) Contact = 4;
    }
    Trace(R, "contact=" $ Contact @ "kind=" $ Kind @ "armed=" $ bArmed @ "rear=" $ bRear @ "blocked=" $ BlockMask);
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
        // A rub lifts off between strokes: keep what it banked for a moment.
        if (bDragging && Owner.Now() - LastContactAt <= ContactGrace) { bResume = true; return 0; }
        if (bDragging) StrokeLost(R, Kind);
        bDragging = false; DragProgress = 0; Banked = 0; StrokeBase = 0; StrokeAt = 0; MaxPush = 0; bResume = false;
        return 0;
    }
    // A contact counts only after ArmDelay and not while blocked (a gun
    // resting on the chest, hip or the other gun when the magazine seats racks
    // nothing until parted). A cylinder never closes on a graze while rounds go in.
    if (!bArmed || (BlockMask & (1 << Contact)) != 0) return 0;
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
            if (bDragging) StrokeLost(R, Kind);
            bDragging = true; DragContact = Contact; DragStart = DragPoint; LastDrag = DragPoint; PeakTravel = 0;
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
        PeakTravel = FMax(PeakTravel, Total);
        // The hip takes a longer, longer-held stroke: a gun brushing the
        // thigh on the way to the intended stroke racked it too eagerly.
        Need = Contact == 4 ? HipStroke : RackStroke;
        DragProgress = FMax(DragProgress, FClamp(Total / Need, 0, 1));
        if (VSize(DragPoint - LastDrag) >= 0.35)
        {
            if (H != None) H.Drag(Mask, Contact == 1 ? DragProgress : -1.0);
            // A rasp that grows toward the rear stop.
            B.QueueHandHaptic(Mask, 0.25 + 0.45 * DragProgress, 0.015);
            LastDrag = DragPoint;
        }
        if (Owner.Now() - ContactAt < (Contact == 4 ? HipContact : MinContact) || Total < Need) return 0;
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
    // Session 20261202-145314: every rack on the other gun covered 6-19 UU;
    // strokes of 5.9-6.5 UU in 0.025-0.05 s were lost by a hair.
    RackStroke=5.0
    RearHold=0.08
    ArmDelay=0.3
    SeparateGap=2.0
    SeparateHold=0.05
    HipStroke=8.0
    // Fast deliberate strokes covered 8-19 UU in 0.04-0.10 s of contact and
    // were lost to a 0.10 s minimum; the arming and the stroke length keep
    // touching guns from racking themselves.
    HipContact=0.06
    StrokeWindow=0.4
    MinContact=0.02
    GunRackReach=7
    PalmRackReach=10
    LatchClear=12
    LatchHold=0.2
}
