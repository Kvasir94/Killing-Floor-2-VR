// Optional body rig. Slots reference owned actors; all ownership changes still
// pass through VRHandInventory. No ammo creation or physical reload shortcut.
// The frame is the bridge's shared body frame (BodyPivot/BodyYaw), which
// follows the Arizona Sunshine 2 rig: docs/re/ARIZONA_SUNSHINE_2_RIG.md.
//
// Slots 0-1 carry long guns behind the shoulders, 2-3 sidearms at the hips,
// 4 the syringe on the left chest and 5 the knife on the right chest. The
// syringe and the knife are taken for a moment, like a pocket: grip at the
// slot (even with a gun in that hand, which goes to its holster), use it, and
// it goes back -- let go at the slot, let go anywhere else (it comes back after
// ReturnDelay), or in toggle grip squeeze again. Either can instead ride a
// forearm, where the other hand takes it. The chest grenade (its own class)
// is placed from here too and can be taken with a gun in the hand.
//
// HOLSTER FIT: the player picks a slot from the VR menu's list; the menu
// closes and that slot's model (theirs, or a stock stand-in) rides in both
// hands; the first trigger puts it where that hand is (at the other wrist:
// onto that forearm), either stick sizes it, Y/B cancels; the list reopens.
class VRBodySlots extends Object;

const SLOTS = 6;
const SYRINGE_SLOT = 4;
const KNIFE_SLOT = 5;
// HOLSTER FIT only: the chest grenade (VRChestGrenade, ChestGrenadeOffset).
const GRENADE_SLOT = 6;
// HOLSTER FIT only: the ammo pouches (VRHandsBridge.AmmoPouchPosition).
const POUCH_SHARED = 7;
const POUCH_LEFT = 8;
const POUCH_RIGHT = 9;
// Where a slot hangs (VRHandsBridge.HolsterFitAnchors).
const ANCHOR_BODY = 0;
const ANCHOR_LEFT_FOREARM = 1;
const ANCHOR_RIGHT_FOREARM = 2;
// Inventory snapshot masks: one bit per slot, plus a stock dual split into
// its VR pair members.
const SNAP_SLOTS = 63;
const SNAP_PAIRED = 1073741824;

struct SlotVisual
{
    var KFSkeletalMeshComponent Mesh;
    var class<KFWeapon> Cls;
    var int Skin;
    var vector Root;
    var quat RootQ;
    // The pose last given, so an unchanged one is not pushed again.
    var vector LastAt;
    var rotator LastRot;
    var float LastScale;
    var bool bShown;
};

var VRHandInventory Inventory;
var VRHandsBridge Bridge;
var KFWeapon Items[SLOTS];
var vector Positions[SLOTS];
var vector DefaultOffsets[SLOTS];
// The order empty slots take new weapons: right shoulder before left, left
// hip before right.
var int FillOrder[SLOTS];
var float DefaultScales[SLOTS];
// Stock models shown while placing a slot the player has nothing for.
var string NominalClassNames[SLOTS];
var int Hover[2];
var rotator Torso;
var bool bInitialized;
var float SlotRadius, ItemSlotRadius;
// What hangs in each holster: a cosmetic copy of the stowed weapon's own
// first-person model and skin (VRSharedWeaponVisual), local to this player.
// It shows only while the weapon is stowed: not held, not thrown or dropped.
var SlotVisual Visuals[SLOTS];
// The hover cue: the mod's guidance ring (as on floor pickups and reload
// steps) around the slot, in the player's colour per group. KF2VRHands.VRHologram cannot
// draw on weapon models in a shipping build (no cached skeletal shader map),
// so the cue stays on the static ring that does.
var StaticMeshComponent HoverRings[2];
var MaterialInstanceConstant RingMaterials[2];
var bool bRingTried;
// Ring palette (VRHandsBridge.RingColor): menu red, turquoise, blue, green,
// yellow, orange, purple, white; linear light.
var LinearColor RingPalette[8];
var string RingPaletteNames[8];
// How each holster carries its gun, in the body frame (X forward, Y right,
// Z up): where the bore points, where the top of the gun faces, and how far
// the model sits from the grab point.
var vector BoreDirection[SLOTS], TopDirection[SLOTS], VisualShift[SLOTS];
// This tick's world frame of each holster (X along the bore, Z the gun's top).
var quat Frames[SLOTS];
// A hand that just left a holster still counts for a moment, so a quick
// flick past the shoulder and a release or squeeze a frame late still stows.
var int RecentHover[2];
var float RecentHoverUntil[2], HoverGrace;

// HOLSTER FIT.
var int PlacingSlot;
var byte bPlaceTriggerUp[2], bPlaceCancelUp[2], bPlaceGripUp[2];
// The grenade preview is the chest grenade itself, so it rides one hand;
// a grip on the other hand moves it there.
var int GrenadeHand;
var float PlaceScale;
var SlotVisual PlaceVisuals[2];
var StaticMeshComponent PouchPreview[2];
// While a pouch is placed, the other placed pouches show where they already
// are (index: slot - POUCH_SHARED).
var StaticMeshComponent PouchGhosts[3];
// The shared pouch snaps onto the body's centre line within this distance.
var float PouchCentreSnap;
var bool bPlaceModelLogged;
var VRBodySlotMarker FitPanel;
var bool bReopenMenu;
var float ForearmSnapRadius;

// A syringe or knife taken from its slot, per hand.
var KFWeapon TempItem[2], TempRestore[2];
var int TempSlot[2];
var float TempDrawnAt[2], TempReleasedAt[2];
var byte bTempThrown[2];
// After a pocket item is let go: whether its firing was ended, and the real
// time by which the heal under way at the release has landed.
var byte bTempStopped[2];
var float TempPaidBy[2];
// The longest a let-go item stays in the hand when nothing is being paid.
var float TempReturnWait;
// Hold grip: a pocket item goes back once its grip, seen held, opens.
var KFWeapon GripWatched[2];
var byte bGripSeen[2];
// Back in its slot only after this time (it was let go away from the slot).
var float ReturnAfter[SLOTS];
var float ReturnDelay;
// A gun put away a moment ago to free the hand for a pocket item or the
// grenade, so it can be handed back afterwards (bHolsterRestoreGun).
var KFWeapon PendingRestore[2];
var float PendingRestoreUntil[2];

// Inventory snapshot (UpdateSnapshot).
var array<KFWeapon> SnapItems;
var array<int> SnapMasks;
var InventoryManager SnapManager;
var VRWeaponPair SnapPending;
var float SnapBuiltAt, ReassignedAt, SnapInterval, SnapLogAt;
var bool bSnapDirty, bReassign;
var int SnapRebuilds, SnapReassigns;
// The slots the held item of each hand takes, for the hover test.
var int HoverMask[2];
// KF2VR_HOLSTER_STOW diagnostics (WatchStowRelease): the grip state last
// frame, what TakeRelease answered since the squeeze, and the release edge
// waiting to be logged (taken at the edge, logged a moment later).
var int StowGripDown[2];
var string StowResult[2];
var float StowNoteAt[2];
var string StowNote[2];
// The stock dual family (its KFWeap_DualBase class) each hip last carried,
// as the dual or one of its VR pair members. The trader turns a pair back
// into the stock dual and a later draw splits it again; across that the
// hip keeps its family instead of taking the starter 9mm.
var class<KFWeapon> HipFamily[2];
// A gun the player stowed at a hip by hand (StowHeld) keeps that hip against
// Reassign (the starter 9mm otherwise gives a hip up to a pair member) until
// it is taken out, leaves the inventory, or the trader rebuilds the loadout.
var KFWeapon ManualHip[2];
var float ManualHipAt[2];
// 1 once the hand-placed gun has been seen out of every hand (stowed): only
// then does a hand holding it again count as taking it out.
var int ManualHipOut[2];
// PICKED PISTOLS TAKE HOLSTERS: a selector-picked one-handed gun waiting to
// be owned in the snapshot (a fresh pair member is not yet) to take its hip.
var KFWeapon PickedClaim[2];
var float PickedClaimUntil[2];
var bool bWasFrozen;
// The ring pose and colour last given (ShowRing).
var vector RingAt[2];
var rotator RingRot[2];
var float RingScale[2], RingLight[2];
var int RingTint[2];
var byte bRingShown[2];
var KFWeapon GrenadeRestore[2];
var byte bSawGrenade[2];
var float GrenadeRestoreUntil[2];

function Initialize(VRHandInventory OwnerInventory)
{
    local int H;
    Inventory = OwnerInventory; Bridge = Inventory.Bridge;
    Torso = Bridge.BodyYaw();
    for (H = 0; H < 2; ++H) { Hover[H] = -1; RecentHover[H] = -1; TempSlot[H] = -1; }
    PlacingSlot = -1;
    for (H = 0; H < 2; ++H) { RingTint[H] = -1; RingLight[H] = -1; }
    SnapBuiltAt = -1000; ReassignedAt = -1000; SnapLogAt = Now();
    bSnapDirty = true;
    bInitialized = true;
    // What the profile gave this session, so a placement that seems lost on
    // restart can be told apart from one never saved.
    for (H = 0; H <= POUCH_RIGHT; ++H)
        if (Bridge.HolsterFitPlaced(H))
            `log("KF2VR holsters: loaded slot" @ H @ "offset=" $ Bridge.HolsterFitOffsets[H]
                @ "anchor=" $ Bridge.HolsterFitAnchor(H) @ "scale=" $ Bridge.HolsterFitScale(H, 0),,'KF2VR');
}

function float Now() { return Bridge.WorldInfo.RealTimeSeconds; }

function VRChestGrenade Grenade()
{
    return Inventory.Input != None ? Inventory.Input.Grenade : None;
}

function bool IsItemSlot(int I) { return I == SYRINGE_SLOT || I == KNIFE_SLOT; }
// May ride a forearm: the pocket items and the grenade.
function bool CanForearm(int I) { return IsItemSlot(I) || I == GRENADE_SLOT; }
function bool IsBackSlot(int I) { return I == 0 || I == 1; }
function bool Placing() { return PlacingSlot >= 0; }

function float RadiusFor(int I) { return IsItemSlot(I) ? ItemSlotRadius : SlotRadius; }

function int Anchor(int I)
{
    return IsItemSlot(I) ? Bridge.HolsterFitAnchor(I) : ANCHOR_BODY;
}

function float SlotScale(int I)
{
    if (I == PlacingSlot) return PlaceScale;
    return IsBackSlot(I) ? 1.0 : Bridge.HolsterFitScale(I, DefaultScales[I]);
}

// ---------------------------------------------------------------- weapons

// A stock dual pistol hangs as its two single pistols, one per hip.
function class<KFWeapon> DisplayClass(KFWeapon W)
{
    local KFWeap_DualBase Dual;
    Dual = KFWeap_DualBase(W);
    if (Dual != None && Dual.SingleClass != None) return Dual.SingleClass;
    return W.Class;
}

// A dual pistol split into VR pair members: the members are what is held and
// holstered meanwhile, and the stock item is hidden.
function bool PairActive(KFWeapon Dual)
{
    local KFWeapon W;
    local VRWeaponPair Pair;
    foreach Bridge.Human.InvManager.InventoryActors(class'KFWeapon', W)
    {
        Pair = class'VRWeaponPair'.static.ForMember(W);
        if (Pair != None && Pair.StockItem == Dual && Pair.PairState == 2) return true;
    }
    return false;
}

function bool IsKnife(KFWeapon W) { return W != None && W.IsA('KFWeap_Edged_Knife'); }
function bool IsSyringe(KFWeapon W) { return W != None && W.IsA('KFWeap_Healer_Syringe'); }

// ---------------------------------------------------------------- inventory snapshot

// The rig runs every frame, and scanning the inventory per slot, per hand
// and per candidate (each scan itself rescanning ownership, the profile table
// and the pair list) cost tens of thousands of script steps a frame. The
// owned weapons and the slots each takes are kept here instead, rebuilt when
// the inventory chain or a pair conversion changes (at most every
// SnapInterval); ownership itself is still checked live on every query.
function InventoryManager LiveManager()
{
    return (Bridge.Human != None && !Bridge.Human.bDeleteMe) ? Bridge.Human.InvManager : None;
}

function bool InventoryChanged()
{
    local Inventory Inv;
    local KFWeapon W;
    local InventoryManager M;
    local int N, Guard;
    M = LiveManager();
    if (M != SnapManager || Inventory.PendingPairConversion != SnapPending) return true;
    if (M == None) return SnapItems.Length != 0;
    for (Inv = M.InventoryChain; Inv != None && Guard < 512; Inv = Inv.Inventory)
    {
        ++Guard;
        W = KFWeapon(Inv);
        if (W == None) continue;
        if (N >= SnapItems.Length || SnapItems[N] != W) return true;
        ++N;
    }
    return N != SnapItems.Length;
}

// Which slots take W (bit per slot), ownership aside; SNAP_PAIRED marks a
// stock dual whose VR pair members are out.
function int SlotMask(KFWeapon W)
{
    local int Profile;
    if (W == None) return 0;
    if (IsSyringe(W)) return 1 << SYRINGE_SLOT;
    if (IsKnife(W)) return 1 << KNIFE_SLOT;
    // The welder belongs to doors, not to a holster.
    if (W.IsA('KFWeap_Welder')) return 0;
    if (KFWeap_DualBase(W) != None)
    {
        if (PairActive(W)) return SNAP_PAIRED;
        if (W.Class != class'KFWeap_SMG_G18' && class'VRSharedWeaponVisual'.static.Profile(DisplayClass(W)) >= 0)
            return (1 << 2) | (1 << 3);
        return 0;
    }
    Profile = Bridge.FindWeaponProfile(W);
    if (Profile < 0 || Profile >= Bridge.WeaponProfiles.Length) return 0;
    if (Bridge.WeaponProfiles[Profile].bOneHanded) return (1 << 2) | (1 << 3);
    if (Bridge.WeaponProfiles[Profile].bFirearm) return (1 << 0) | (1 << 1);
    return 0;
}

function RebuildSnapshot()
{
    local KFWeapon W;
    local InventoryManager M;
    SnapItems.Length = 0;
    SnapMasks.Length = 0;
    M = LiveManager();
    SnapManager = M;
    SnapPending = Inventory.PendingPairConversion;
    if (M != None)
        foreach M.InventoryActors(class'KFWeapon', W)
        {
            SnapItems.AddItem(W);
            SnapMasks.AddItem(SlotMask(W));
        }
    SnapBuiltAt = Now();
    bSnapDirty = false;
    ++SnapRebuilds;
}

// Rebuilds the snapshot when the inventory changed, then (outside a freeze)
// reassigns the slots; a few lines a while show how often that happens.
function UpdateSnapshot()
{
    if (InventoryChanged()) bSnapDirty = true;
    if (bSnapDirty && Now() - SnapBuiltAt >= SnapInterval) { RebuildSnapshot(); bReassign = true; }
    // No reassignment while the trader is open or a pair is converting: the
    // pair's members vanish there and its stock dual comes back a moment later.
    if (Frozen())
    {
        if (TraderOpen()) { ManualHip[0] = None; ManualHip[1] = None; PickedClaim[0] = None; PickedClaim[1] = None; }
        if (!bWasFrozen) `log("KF2VR holsters: slots frozen (trader or pair conversion)",,'KF2VR');
        bWasFrozen = true;
        return;
    }
    if (bWasFrozen)
    {
        bWasFrozen = false; bReassign = true; ReassignedAt = -1000;
        `log("KF2VR holsters: slots unfrozen hips=" $ HipName(2) $ "," $ HipName(3)
            @ "families=" $ HipFamily[0] $ "," $ HipFamily[1],,'KF2VR');
    }
    if (bReassign && Now() - ReassignedAt >= SnapInterval) { Reassign(); ReassignedAt = Now(); bReassign = false; ++SnapReassigns; }
    if (Now() - SnapLogAt >= 10.0)
    {
        if (SnapRebuilds > 0 || SnapReassigns > 0)
            `log("KF2VR holsters: snapshot rebuilds=" $ SnapRebuilds @ "reassigns=" $ SnapReassigns
                @ "in" @ int(Now() - SnapLogAt) $ "s weapons=" $ SnapItems.Length,,'KF2VR');
        SnapRebuilds = 0; SnapReassigns = 0; SnapLogAt = Now();
    }
}

// The live half of VRHeldInventory.IsOwned; chain membership is the snapshot's.
function int OwnedIndex(KFWeapon W)
{
    local KFPawn_Human H;
    H = Inventory.Registry.Human;
    if (W == None || W.bDeleteMe || H == None || H.bDeleteMe || Inventory.Registry.PC == None
        || Inventory.Registry.PC.Pawn != H || H.InvManager == None || W.Instigator != H
        || W.InvManager != H.InvManager || W.InvManager != SnapManager) return -1;
    return SnapItems.Find(W);
}

// The slots W takes now (bit per slot), or 0 when it is not owned.
function int CompatibleMask(KFWeapon W)
{
    local int K;
    K = OwnedIndex(W);
    return K >= 0 ? (SnapMasks[K] & SNAP_SLOTS) : 0;
}

function bool Compatible(int Slot, KFWeapon W)
{
    return (CompatibleMask(W) & (1 << Slot)) != 0;
}

function bool Frozen()
{
    return Inventory.PendingPairConversion != None || TraderOpen();
}

function bool TraderOpen()
{
    local KFInventoryManager M;
    local KFGFxMoviePlayer_Manager Menus;
    M = KFInventoryManager(LiveManager());
    if (M != None && M.bServerTraderMenuOpen) return true;
    Menus = Bridge.PC != None ? Bridge.PC.MyGFxManager : None;
    return Menus != None && Menus.bMenusOpen && Menus.TraderMenu != None && Menus.CurrentMenu == Menus.TraderMenu;
}

// The stock dual family W belongs to: the dual itself or a VR pair member.
function class<KFWeapon> FamilyOf(KFWeapon W)
{
    local VRWeaponPair Pair;
    if (W == None) return None;
    if (KFWeap_DualBase(W) != None) return W.Class;
    Pair = class'VRWeaponPair'.static.ForMember(W);
    if (Pair != None && Pair.StockItem != None) return Pair.StockItem.Class;
    return None;
}

function bool IsPairMember(KFWeapon W)
{
    return W != None && class'VRWeaponPair'.static.ForMember(W) != None;
}

// The pistol every loadout starts with (not a pair member, which subclasses it).
function bool IsStarterPistol(KFWeapon W)
{
    return W != None && W.Class == class'KFWeap_Pistol_9mm';
}

function bool FamilyOwned(class<KFWeapon> F)
{
    local int K;
    for (K = 0; K < SnapItems.Length; ++K)
        if (OwnedIndex(SnapItems[K]) >= 0 && FamilyOf(SnapItems[K]) == F) return true;
    return false;
}

// For hip I: an unassigned pair member that fits (its own family and side
// first), or with bFamilyOnly only of the hip's remembered family.
function KFWeapon PairMemberFor(int I, bool bFamilyOnly)
{
    local int K, Score, Best;
    local KFWeapon W, Pick;
    local VRWeaponPair Pair;
    Best = -1;
    for (K = 0; K < SnapItems.Length; ++K)
    {
        W = SnapItems[K];
        if (!IsPairMember(W) || !Compatible(I, W) || IsAssigned(W)) continue;
        Pair = class'VRWeaponPair'.static.ForMember(W);
        Score = 0;
        if (HipFamily[I - 2] != None && FamilyOf(W) == HipFamily[I - 2]) Score += 2;
        else if (bFamilyOnly) continue;
        // The left hip draws member 0, the right hip member 1 (DrawFrom).
        if (Pair.Members[I == 2 ? 0 : 1] == W) Score += 1;
        if (Score > Best) { Best = Score; Pick = W; }
    }
    return Pick;
}

// For an empty hip that remembers a family: that family's pair member, else
// its stock dual (which may hang on both hips).
function KFWeapon FamilyPick(int I)
{
    local int K;
    local KFWeapon W;
    if (HipFamily[I - 2] == None) return None;
    W = PairMemberFor(I, true);
    if (W != None) return W;
    for (K = 0; K < SnapItems.Length; ++K)
        if (SnapItems[K].Class == HipFamily[I - 2] && Compatible(I, SnapItems[K])) return SnapItems[K];
    return None;
}

function string HipName(int I)
{
    return Items[I] != None ? string(Items[I].Class.Name) : "none";
}

function int AssignedCount(KFWeapon W)
{
    local int I, Count;
    for (I = 0; I < SLOTS; ++I) if (Items[I] == W) ++Count;
    return Count;
}

// An owned weapon this slot takes that has no slot yet. New guns (bought,
// picked up) find their holster here without the wheel.
function KFWeapon UnassignedFor(int Slot, optional bool bNoStarter)
{
    local int K;
    // A pair member goes before the starter 9mm at a hip.
    if ((Slot == 2 || Slot == 3) && !bNoStarter)
        for (K = 0; K < SnapItems.Length; ++K)
            if (IsPairMember(SnapItems[K]) && Compatible(Slot, SnapItems[K]) && !IsAssigned(SnapItems[K])) return SnapItems[K];
    for (K = 0; K < SnapItems.Length; ++K)
        if (Compatible(Slot, SnapItems[K]) && !IsAssigned(SnapItems[K])
            && !(bNoStarter && IsStarterPistol(SnapItems[K]))) return SnapItems[K];
    return None;
}

function bool IsAssigned(KFWeapon W)
{
    local int I;
    for (I = 0; I < SLOTS; ++I) if (Items[I] == W) return true;
    return false;
}

// Owned, and neither in a hand nor out in the world (thrown, dropped,
// returning): the weapon is in its holster.
function bool Stowed(KFWeapon W)
{
    local VRWeaponRuntime R;
    local VRLocalWeaponDrops Drops;
    local int I, K;
    K = OwnedIndex(W);
    if (K < 0) return false;
    if ((SnapMasks[K] & SNAP_PAIRED) != 0) return false;
    // Registry.FindItem without its second ownership scan.
    for (I = 0; I < Inventory.Registry.Items.Length; ++I)
        if (Inventory.Registry.Items[I] != None && Inventory.Registry.Items[I].Item == W)
        { R = Inventory.Registry.Items[I]; break; }
    if (R == None) return true;
    if (R.PrimaryHand >= 0 || R.SupportHand >= 0 || R.WorldDropped != 0) return false;
    Drops = Inventory.LocalDrops;
    if (Drops != None)
        for (I = 0; I < Drops.Drops.Length; ++I)
            if (Drops.Drops[I].Runtime == R) return false;
    return true;
}

// In the slot and back from a throw: what an empty reach can take.
function bool Available(int I)
{
    return Items[I] != None && Stowed(Items[I]) && Now() >= ReturnAfter[I];
}

// Whether hand H holding R (or nothing) is answered by slot I.
function bool SlotAnswers(int I, int H, VRWeaponRuntime R)
{
    // A hand cannot reach the slot on its own forearm.
    if (Anchor(I) == H + 1) return false;
    if (IsItemSlot(I))
        return Items[I] != None && (Available(I) || (R != None && R.Item == Items[I]));
    // An empty hand only answers to a slot with something to draw, so an
    // empty holster neither buzzes nor swallows the squeeze.
    if (R == None) return Available(I);
    return (HoverMask[H] & (1 << I)) != 0;
}

// ---------------------------------------------------------------- frames

// The frame a holster carries its gun in, relative to its anchor: the
// authored default, or the hand rotation saved by HOLSTER FIT.
function quat DefaultFrame(int I)
{
    local vector Bore, Top, Side;
    Bore = Normal(BoreDirection[I]);
    Top = Normal(TopDirection[I]);
    Side = Normal(Top cross Bore);
    Top = Normal(Bore cross Side);
    return QuatFromRotator(OrthoRotation(Bore, Side, Top));
}

function quat SlotFrame(int I)
{
    if (Bridge.HolsterFitPlaced(I) && I < Bridge.HolsterFitRotations.Length)
        return QuatFromRotator(Bridge.HolsterFitRotations[I]);
    return DefaultFrame(I);
}

function rotator HandRotation(int Hand)
{
    return Hand == 0 ? Bridge.LeftRotation : Bridge.RightRotation;
}

// The anchor frame a slot's offset and rotation are kept in: the body, or a
// rendered forearm (wrist), so a forearm slot rides with that arm.
function AnchorFrame(int A, out vector At, out quat Q)
{
    if (A == ANCHOR_LEFT_FOREARM || A == ANCHOR_RIGHT_FOREARM)
    {
        At = Bridge.RenderedHandPosition(A - 1);
        Q = Bridge.RenderedHandRotation(A - 1);
        return;
    }
    At = Bridge.BodyPivot();
    Q = QuatFromRotator(Torso);
}

function PlaceSlot(int I)
{
    local vector At;
    local quat Q;
    AnchorFrame(Anchor(I), At, Q);
    if (Anchor(I) == ANCHOR_BODY) Positions[I] = At + QuatRotateVector(Q, Bridge.BodyHolsterOffset(I, DefaultOffsets[I]));
    else Positions[I] = At + QuatRotateVector(Q, Bridge.HolsterFitOffsets[I]);
    Frames[I] = QuatProduct(Q, SlotFrame(I));
}

// ---------------------------------------------------------------- HOLSTER FIT

function bool BeginPlacement(int Slot, optional int PointerHand)
{
    local int H;
    if (!bInitialized || Slot < 0 || Slot > POUCH_RIGHT) return false;
    if (Slot == GRENADE_SLOT && Grenade() == None) return false;
    PlacingSlot = Slot;
    PlaceScale = 1.0;
    if (Slot >= GRENADE_SLOT) PlaceScale = Bridge.HolsterFitScale(Slot, 1.0);
    else if (!IsBackSlot(Slot)) PlaceScale = Bridge.HolsterFitScale(Slot, DefaultScales[Slot]);
    GrenadeHand = Clamp(PointerHand, 0, 1);
    for (H = 0; H < 2; ++H) { bPlaceTriggerUp[H] = 0; bPlaceCancelUp[H] = 0; bPlaceGripUp[H] = 0; }
    Inventory.Pulse(0); Inventory.Pulse(1);
    return true;
}

function EndPlacement(bool bCancelled)
{
    PlacingSlot = -1;
    HideVisual(PlaceVisuals[0]); HideVisual(PlaceVisuals[1]);
    HidePouchPreview();
    // Back to the list once the triggers are up (UpdateReopen).
    bReopenMenu = true;
}

// While placing, both hands' sticks size the model instead of moving or
// turning (VRDualHandInput.UpdateLocomotion).
function bool CarryingSlot(int Hand)
{
    return Placing() && Hand >= 0 && Hand < 2;
}

// The grenade as a slot: where its grab point is, how it is turned and sized.
// VRChestGrenade asks this first; false keeps its own chest placement
// (ChestGrenadeOffset, from older calibration) until HOLSTER FIT places it.
function bool GrenadeFrame(out vector GrabAt, out quat Q, out float Size)
{
    local vector At;
    local quat AQ;
    if (!bInitialized) return false;
    if (PlacingSlot == GRENADE_SLOT)
    {
        GrabAt = Bridge.PalmPosition(GrenadeHand);
        Q = QuatFromRotator(HandRotation(GrenadeHand));
        Size = PlaceScale;
        return true;
    }
    if (!Bridge.HolsterFitPlaced(GRENADE_SLOT) || GRENADE_SLOT >= Bridge.HolsterFitRotations.Length) return false;
    AnchorFrame(Bridge.HolsterFitAnchor(GRENADE_SLOT), At, AQ);
    GrabAt = At + QuatRotateVector(AQ, Bridge.HolsterFitOffsets[GRENADE_SLOT]);
    Q = QuatProduct(AQ, QuatFromRotator(Bridge.HolsterFitRotations[GRENADE_SLOT]));
    Size = Bridge.HolsterFitScale(GRENADE_SLOT, 1.0);
    return true;
}

// A hand cannot take the grenade off its own forearm.
function bool GrenadeOnForearmOf(int Hand)
{
    return bInitialized && PlacingSlot != GRENADE_SLOT && Bridge.HolsterFitAnchor(GRENADE_SLOT) == Hand + 1;
}

// Within reach of the other hand's wrist: the syringe, knife or grenade goes
// onto that forearm instead of the body.
function int DropAnchor(int Hand, int Slot)
{
    local int Other;
    Other = 1 - Hand;
    if (!CanForearm(Slot) || (Bridge.NativeValidMask & (1 << Other)) == 0) return ANCHOR_BODY;
    if (VSize(Bridge.PalmPosition(Hand) - Bridge.RenderedHandPosition(Other)) <= ForearmSnapRadius) return Other + 1;
    return ANCHOR_BODY;
}

// Called by VRDualHandInput instead of either hand's normal input while
// placing. Buttons must be seen up once: the menu click is still held.
function PlacementInput(int Hand, bool Trigger, bool Cancel, bool Grip)
{
    local int A, Slot;
    local vector At, Offset;
    local quat Q;
    if (!Placing() || Hand < 0 || Hand > 1) return;
    if (!Trigger) bPlaceTriggerUp[Hand] = 1;
    if (!Cancel) bPlaceCancelUp[Hand] = 1;
    if (!Grip) bPlaceGripUp[Hand] = 1;
    if (Cancel && bPlaceCancelUp[Hand] != 0)
    {
        if (Bridge.PC != None) Bridge.PC.ClientMessage("Holster unchanged.");
        EndPlacement(true);
        return;
    }
    if (PlacingSlot == GRENADE_SLOT && Grip && bPlaceGripUp[Hand] != 0)
    {
        bPlaceGripUp[Hand] = 0;
        if (GrenadeHand != Hand) { GrenadeHand = Hand; Inventory.Pulse(Hand); }
    }
    // The grenade is only in one hand: that hand's trigger puts it down.
    if (PlacingSlot == GRENADE_SLOT && Hand != GrenadeHand) return;
    if (!Trigger || bPlaceTriggerUp[Hand] == 0) return;
    A = DropAnchor(Hand, PlacingSlot);
    AnchorFrame(A, At, Q);
    Offset = QuatRotateVector(QuatInvert(Q), Bridge.PalmPosition(Hand) - At);
    // The shared pouch sits on the body's centre line unless clearly off it.
    if (PlacingSlot == POUCH_SHARED && Abs(Offset.Y) <= PouchCentreSnap) Offset.Y = 0;
    // Mirrored akimbo pouches are one pair: the hip a pouch is put on names
    // it, whichever row was picked. Either palm carries the stand-in, so a
    // "left" pouch put on the right hip used to cross the pair, and each gun's
    // magazine and hip loader then sat on the opposite hip. Body frame +Y is
    // the right. SEPARATE keeps each row's own placement as chosen.
    Slot = PlacingSlot;
    if (!Bridge.bSeparateAkimboPouches && A == ANCHOR_BODY
        && (Slot == POUCH_LEFT || Slot == POUCH_RIGHT) && Abs(Offset.Y) > 1)
        Slot = Offset.Y < 0 ? POUCH_LEFT : POUCH_RIGHT;
    Bridge.SetHolsterFit(Slot, Offset,
        QuatToRotator(QuatProduct(QuatInvert(Q), QuatFromRotator(HandRotation(Hand)))),
        A, PlaceScale);
    if (!Bridge.bSeparateAkimboPouches) Bridge.MirrorAkimboPouch(Slot);
    Inventory.Pulse(Hand);
    if (Bridge.PC != None) Bridge.PC.ClientMessage("Holster saved.");
    EndPlacement(false);
}

function UpdatePlacement(float DeltaTime)
{
    local int H;
    local float Y;
    if ((Bridge.NativeValidMask & 3) == 0) { EndPlacement(true); return; }
    // The chest grenade follows GrenadeFrame by itself while it is placed.
    if (IsBackSlot(PlacingSlot)) return;
    // Either stick sizes it; the long guns behind the back keep theirs.
    for (H = 0; H < 2; ++H)
    {
        Y = H == 0 ? Bridge.LeftStickY : Bridge.RightStickY;
        if (Abs(Y) > 0.2 && Abs(Y) <= 1) PlaceScale = FClamp(PlaceScale * (1 + Y * DeltaTime * 0.8), 0.3, 1.6);
    }
}

// The menu comes back to the holster list after a placement, once both
// triggers are up so the saving pull cannot also click a menu row.
function UpdateReopen()
{
    local VRSessionUI Session;
    if (!bReopenMenu || (Bridge.NativeTriggerMask & 3) != 0) return;
    bReopenMenu = false;
    Session = Bridge.MenuSession();
    if (Session != None) Session.ReopenHolsters();
}

// The model a placement shows: the player's own, else a stock stand-in.
function bool PlacementModel(out class<KFWeapon> C, out int Skin, out float BaseScale)
{
    local KFWeapon W;
    if (PlacingSlot < 0 || PlacingSlot >= SLOTS) return false;
    W = Items[PlacingSlot];
    if (W == None)
        foreach Bridge.Human.InvManager.InventoryActors(class'KFWeapon', W)
            if (Compatible(PlacingSlot, W)) break;
    if (W != None && Compatible(PlacingSlot, W))
    {
        C = DisplayClass(W); Skin = W.SkinItemId; BaseScale = MeshScale(W);
        return true;
    }
    C = class<KFWeapon>(DynamicLoadObject(NominalClassNames[PlacingSlot], class'Class', true));
    Skin = 0; BaseScale = 1.0;
    return C != None;
}

// The stand-in when the slot's own stock model cannot be built: the 9mm every
// loadout carries, so a placement never rides an empty hand.
function bool FallbackModel(out class<KFWeapon> C, out int Skin, out float BaseScale)
{
    local KFWeapon W;
    foreach Bridge.Human.InvManager.InventoryActors(class'KFWeapon', W)
        if (W.Class == class'KFWeap_Pistol_9mm' || (C == None && Bridge.OneHandedFirearm(W) && KFWeap_DualBase(W) == None))
        { C = W.Class; Skin = W.SkinItemId; BaseScale = MeshScale(W); }
    if (C == None) C = class<KFWeapon>(DynamicLoadObject("KFGameContent.KFWeap_Pistol_9mm", class'Class', true));
    return C != None;
}

function UpdatePlaceVisuals()
{
    local int H;
    local class<KFWeapon> C;
    local int Skin;
    local float BaseScale;
    if (PlacingSlot >= SLOTS) { HideVisual(PlaceVisuals[0]); HideVisual(PlaceVisuals[1]); return; }
    if (!PlacementModel(C, Skin, BaseScale) || !EnsureVisual(PlaceVisuals[0], C, Skin))
    {
        if (!bPlaceModelLogged)
            `log("KF2VR holsters: no stand-in model for slot" @ PlacingSlot @ "class=" $ C $ ", using the 9mm",,'KF2VR');
        bPlaceModelLogged = true;
        C = None;
        if (!FallbackModel(C, Skin, BaseScale))
        { HideVisual(PlaceVisuals[0]); HideVisual(PlaceVisuals[1]); return; }
    }
    for (H = 0; H < 2; ++H)
    {
        if ((Bridge.NativeValidMask & (1 << H)) == 0) HideVisual(PlaceVisuals[H]);
        else PoseVisual(PlaceVisuals[H], C, Skin, BaseScale, Bridge.PalmPosition(H),
            QuatFromRotator(HandRotation(H)), PlacingSlot, PlaceScale);
    }
}

function UpdateFitPanel()
{
    if (!Placing()) { if (FitPanel != None) FitPanel.HideSelector(); return; }
    if (FitPanel == None)
    {
        FitPanel = Bridge.Spawn(class'VRBodySlotMarker', Bridge);
        if (FitPanel == None) return;
        FitPanel.Rig = self;
        if (!FitPanel.InitializeSelector(Inventory.Input, 0)) { FitPanel.Destroy(); FitPanel = None; return; }
    }
    FitPanel.Slot = PlacingSlot;
    FitPanel.Display.bNeedsUpdate = true;
    FitPanel.PlaceSelector();
}

// ---------------------------------------------------------------- update

// Which weapon hangs where: what no longer fits leaves, empty slots take
// what has no slot yet. Runs only after an inventory change (UpdateSnapshot)
// or a stow moved a gun between slots.
function Reassign()
{
    local int I, K, N;
    local class<KFWeapon> F;
    local string Before;
    Before = HipName(2) $ "," $ HipName(3);
    // Each hip remembers the dual family it carries; a family no longer owned
    // (sold) is forgotten.
    for (I = 2; I <= 3; ++I)
    {
        F = Compatible(I, Items[I]) ? FamilyOf(Items[I]) : None;
        if (F != None) HipFamily[I - 2] = F;
        else if (HipFamily[I - 2] != None && !FamilyOwned(HipFamily[I - 2])) HipFamily[I - 2] = None;
    }
    for (K = 0; K < SLOTS; ++K)
    {
        I = FillOrder[K];
        // A hip filled by hand keeps its gun while that gun is still owned.
        if ((I == 2 || I == 3) && ManualHip[I - 2] != None)
        {
            if (Items[I] == ManualHip[I - 2] && Compatible(I, Items[I])) continue;
            ManualHip[I - 2] = None;
        }
        if (Items[I] != None && !Compatible(I, Items[I])) Items[I] = None;
        // The starter 9mm never keeps a hip a pair member has no slot for.
        if ((I == 2 || I == 3) && IsStarterPistol(Items[I]) && PairMemberFor(I, false) != None) Items[I] = None;
        // A dual pistol on both hips gives the right one up to another pistol
        // (not to the starter 9mm, which would keep it after the pair splits).
        if (I == 3 && Items[I] != None && KFWeap_DualBase(Items[I]) != None && AssignedCount(Items[I]) > 1
            && UnassignedFor(I, true) != None) { Items[I] = None; HipFamily[1] = None; }
        if (Items[I] == None && (I == 2 || I == 3)) Items[I] = FamilyPick(I);
        if (Items[I] == None) Items[I] = UnassignedFor(I);
        // Nothing else for this hip: a dual pistol fills both.
        if (Items[I] == None && (I == 2 || I == 3))
            for (N = 0; N < SnapItems.Length; ++N)
                if (Compatible(I, SnapItems[N]) && KFWeap_DualBase(SnapItems[N]) != None) { Items[I] = SnapItems[N]; break; }
    }
    if (Before != (HipName(2) $ "," $ HipName(3)))
        `log("KF2VR holsters: hips" @ Before @ "->" @ HipName(2) $ "," $ HipName(3)
            @ "families=" $ HipFamily[0] $ "," $ HipFamily[1],,'KF2VR');
}

function Update(float DeltaTime)
{
    local int I, H, OldHover;
    local float Distance, Nearest;
    local VRWeaponRuntime R;
    if (!bInitialized) return;
    UpdateReopen();
    if (!Inventory.ContextValid())
    {
        for (I = 0; I < SLOTS; ++I) HideVisual(Visuals[I]);
        HideRing(0); HideRing(1);
        if (Placing()) EndPlacement(true);
        UpdateFitPanel();
        return;
    }
    // Pure function of the current head pose: no deadzone, no catch-up.
    Torso = Bridge.BodyYaw();
    UpdateSnapshot();
    for (I = 0; I < SLOTS; ++I) PlaceSlot(I);
    if (Placing()) UpdatePlacement(DeltaTime);
    for (H = 0; H < 2; ++H)
    {
        OldHover = Hover[H]; Hover[H] = -1; Nearest = 1000000;
        if ((Bridge.NativeValidMask & (1 << H)) == 0 || Inventory.Input.SelectorHoldsHand(H) || Placing())
        { RecentHover[H] = -1; continue; }
        R = Inventory.Registry.GetPrimary(H);
        HoverMask[H] = R != None ? CompatibleMask(R.Item) : 0;
        for (I = 0; I < SLOTS; ++I)
        {
            if (!SlotAnswers(I, H, R)) continue;
            Distance = VSize(Bridge.PalmPosition(H) - Positions[I]);
            // The hovered holster lets go at 1.25x the radius it takes to
            // enter, so the boundary cannot chatter at the edge of reach.
            if (I == OldHover) Distance *= 0.8;
            if (Distance < RadiusFor(I) && Distance < Nearest) { Nearest = Distance; Hover[H] = I; }
        }
        // Leaving a holster keeps it as the hand's recent one for a moment.
        if (OldHover >= 0 && Hover[H] != OldHover)
        { RecentHover[H] = OldHover; RecentHoverUntil[H] = Now() + HoverGrace; }
        if (Hover[H] >= 0 && OldHover != Hover[H]) Inventory.Pulse(H);
    }
    for (H = 0; H < 2; ++H) { WatchItemGrip(H); UpdateTemp(H); UpdateGrenadeRestore(H); UpdateHoverRing(H); WatchStowRelease(H); }
    UpdatePickedClaims();
    // A hand-stowed gun taken out again lets its hip go back to the default.
    for (I = 0; I < 2; ++I)
    {
        if (ManualHip[I] == None) continue;
        if ((Inventory.Registry.GetPrimary(0) != None && Inventory.Registry.GetPrimary(0).Item == ManualHip[I])
            || (Inventory.Registry.GetPrimary(1) != None && Inventory.Registry.GetPrimary(1).Item == ManualHip[I]))
        { if (ManualHipOut[I] != 0) ManualHip[I] = None; }
        else ManualHipOut[I] = 1;
    }
    // A forearm slot's model is posed in PlaceLate, after this frame's hands.
    for (I = 0; I < SLOTS; ++I) if (Anchor(I) == ANCHOR_BODY) UpdateSlotVisual(I);
    if (Placing()) UpdatePlaceVisuals();
    if (Placing()) UpdatePouchPreview(); else HidePouchPreview();
    UpdateFitPanel();
}

// After the hands are placed for the frame (VRHandInventory.PlaceAll, as the
// chest grenade): a slot on a forearm and what rides the palms while placing
// follow this frame's rendered arm, not the one before, so they never trail
// or double behind a moving hand.
function PlaceLate()
{
    local int I, H;
    if (!bInitialized || !Inventory.ContextValid()) return;
    for (I = 0; I < SLOTS; ++I)
    {
        if (Anchor(I) == ANCHOR_BODY) continue;
        PlaceSlot(I);
        UpdateSlotVisual(I);
    }
    for (H = 0; H < 2; ++H) UpdateHoverRing(H);
    if (Placing()) { UpdatePlaceVisuals(); UpdatePouchPreview(); }
}

// ---------------------------------------------------------------- visuals

function float MeshScale(KFWeapon W)
{
    return (W != None && W.MySkelMesh != None && W.MySkelMesh.Scale > 0) ? W.MySkelMesh.Scale : 1.0;
}

function HideVisual(out SlotVisual V)
{
    if (V.Mesh != None && V.bShown) V.Mesh.SetHidden(true);
    V.bShown = false;
}

function DropVisual(out SlotVisual V)
{
    if (V.Mesh == None) return;
    if (Bridge != None) Bridge.DetachComponent(V.Mesh);
    V.Mesh = None;
    V.Cls = None;
    V.bShown = false;
}

function bool EnsureVisual(out SlotVisual V, class<KFWeapon> C, int Skin)
{
    local int P;
    if (V.Mesh != None && V.Cls == C)
    {
        if (V.Skin != Skin)
        {
            class'VRSharedWeaponVisual'.static.ApplySkin(V.Mesh, C, Skin);
            V.Skin = Skin;
        }
        return true;
    }
    DropVisual(V);
    P = class'VRSharedWeaponVisual'.static.Profile(C);
    if (P < 0) return false;
    V.Mesh = new(Bridge) class'KFSkeletalMeshComponent';
    if (!class'VRSharedWeaponVisual'.static.Configure(V.Mesh, C, Skin)) { V.Mesh = None; return false; }
    V.Cls = C; V.Skin = Skin;
    V.Mesh.SetAbsolute(true, true, true);
    V.Mesh.SetHidden(true);
    V.Mesh.CastShadow = false;
    V.Mesh.bCastDynamicShadow = false;
    V.Mesh.SetLightingChannels(Bridge.Human != None ? Bridge.Human.Mesh.LightingChannels : V.Mesh.LightingChannels);
    Bridge.AttachComponent(V.Mesh);
    class'VRSharedWeaponVisual'.static.Idle(Bridge, V.Mesh, C);
    // No spare magazine, vials or shells hanging beside the holster.
    class'VRSharedWeaponVisual'.static.HideSpareLoads(V.Mesh, C);
    // The root bone's place in the model, read while the component is at the
    // origin with no rotation and scale 1 (Configure set them).
    V.Root = V.Mesh.GetBoneLocation(Bridge.WeaponProfiles[P].RootBone);
    V.RootQ = V.Mesh.GetBoneQuaternion(Bridge.WeaponProfiles[P].RootBone);
    return true;
}

// The model with its bore along Frame's X and its grab point at At, sized by
// Size on top of its own first-person scale. Slot I supplies the authored
// model offset (VisualShift).
function PoseVisual(out SlotVisual V, class<KFWeapon> C, int Skin, float BaseScale,
    vector At, quat Frame, int I, float Size)
{
    local int P;
    local float Scale;
    local quat Q;
    local rotator Rot;
    local vector Origin;
    if (C == None || !EnsureVisual(V, C, Skin)) { HideVisual(V); return; }
    P = class'VRSharedWeaponVisual'.static.Profile(C);
    if (P < 0) { HideVisual(V); return; }
    // The frame, then the root bone from the profile's authored bore
    // rotation, then the component from the root's place in the model (as
    // VRWorldDropGun places its shared visual).
    Q = QuatProduct(QuatProduct(Frame, QuatInvert(QuatFromRotator(Bridge.WeaponProfiles[P].BoreRotation))),
        QuatInvert(V.RootQ));
    Scale = BaseScale * Size;
    Rot = QuatToRotator(Q);
    // VisualShift is authored in the body frame for the default carry; keep
    // it in the gun's own frame so a hand-placed angle carries it along.
    Origin = At + QuatRotateVector(Frame, QuatRotateVector(QuatInvert(DefaultFrame(I)), VisualShift[I] * Size))
        - QuatRotateVector(Q, V.Root * Scale);
    // PlaceAll runs several times a frame: an unchanged pose is not pushed
    // (and the skeletal mesh not force-updated) again.
    if (V.bShown && V.LastScale == Scale && V.LastRot == Rot && V.LastAt == Origin) return;
    V.Mesh.SetScale(Scale);
    V.Mesh.SetRotation(Rot);
    V.Mesh.SetTranslation(Origin);
    if (!V.bShown) V.Mesh.SetHidden(false);
    V.Mesh.ForceUpdate(true);
    V.LastScale = Scale; V.LastRot = Rot; V.LastAt = Origin; V.bShown = true;
}

function PoseWeapon(out SlotVisual V, KFWeapon W, int I, float Size)
{
    if (W == None) { HideVisual(V); return; }
    PoseVisual(V, DisplayClass(W), W.SkinItemId, MeshScale(W), Positions[I], Frames[I], I, Size);
}

function UpdateSlotVisual(int I)
{
    if (I == PlacingSlot || !Available(I)) { HideVisual(Visuals[I]); return; }
    PoseWeapon(Visuals[I], Items[I], I, SlotScale(I));
}

// The guidance ring around the slot a hand is at, turned to the eyes and
// breathing gently, as the pickup and reload rings do. Its colour,
// brightness and size are the player's per group (HOLSTERS & POUCHES).
function int RingGroup(int I)
{
    if (I < 2) return 0;
    if (I < 4) return 1;
    return I == SYRINGE_SLOT ? 2 : 3;
}

function bool EnsureRing(int H)
{
    local Material Parent;
    local Texture2D White;
    local StaticMesh Mesh;
    if (HoverRings[H] != None) return true;
    if (bRingTried && RingMaterials[0] == None) return false;
    bRingTried = true;
    Parent = Material(DynamicLoadObject("ENV_Sanitarium_MAT.ENV_Sanitarium__Emmisive_Translucent_Decal", class'Material', true));
    White = Texture2D(DynamicLoadObject("EngineResources.WhiteSquareTexture", class'Texture2D', true));
    Mesh = StaticMesh(DynamicLoadObject("KF2VRHands.VRReloadRing", class'StaticMesh', true));
    if (Parent == None || White == None || Mesh == None) return false;
    RingMaterials[H] = new(Bridge) class'MaterialInstanceConstant';
    RingMaterials[H].SetParent(Parent);
    RingMaterials[H].SetTextureParameterValue('Texture_D', White);
    HoverRings[H] = new(Bridge) class'StaticMeshComponent';
    HoverRings[H].SetStaticMesh(Mesh);
    HoverRings[H].SetMaterial(0, RingMaterials[H]);
    HoverRings[H].SetAbsolute(true, true, true);
    HoverRings[H].SetActorCollision(false, false);
    HoverRings[H].SetTraceBlocking(false, false);
    HoverRings[H].CastShadow = false;
    HoverRings[H].bCastDynamicShadow = false;
    HoverRings[H].SetHidden(true);
    Bridge.AttachComponent(HoverRings[H]);
    return true;
}

function HideRing(int H)
{
    if (HoverRings[H] != None && bRingShown[H] != 0) HoverRings[H].SetHidden(true);
    bRingShown[H] = 0;
}

// Radius in UU (the ring mesh is 1 UU), brightness 0-100.
function ShowRing(int H, vector At, float Radius, int Tint, int Brightness)
{
    local vector ToEye, Where;
    local rotator Facing;
    local float Light, Size;
    if (!EnsureRing(H)) return;
    Light = FClamp(Brightness / 100.0, 0.05, 1.0);
    Tint = Clamp(Tint, 0, 7);
    // The material only when its colour or brightness changed.
    if (RingTint[H] != Tint || RingLight[H] != Light)
    {
        RingMaterials[H].SetVectorParameterValue('Vector_Glow_Color', RingPalette[Tint]);
        RingMaterials[H].SetScalarParameterValue('Scalar_Glow_Intensity', 1.0 + 3.0 * Light);
        RingMaterials[H].SetScalarParameterValue('Scalar_Opacity', 0.2 + 0.7 * Light);
        RingTint[H] = Tint; RingLight[H] = Light;
    }
    ToEye = Normal(Bridge.HeadPosition - At);
    Where = At + ToEye * 2;
    Facing = rotator(ToEye);
    Size = Radius * (1.0 + 0.08 * Sin(Now() * 6.0));
    if (bRingShown[H] != 0 && RingAt[H] == Where && RingRot[H] == Facing && RingScale[H] == Size) return;
    HoverRings[H].SetTranslation(Where);
    HoverRings[H].SetRotation(Facing);
    HoverRings[H].SetScale(Size);
    if (bRingShown[H] == 0) HoverRings[H].SetHidden(false);
    HoverRings[H].ForceUpdate(true);
    RingAt[H] = Where; RingRot[H] = Facing; RingScale[H] = Size; bRingShown[H] = 1;
}

function UpdateHoverRing(int H)
{
    local int I, G;
    local float Reach;
    local VRChestGrenade Chest;
    local VRWeaponRuntime R;
    // Placing: the slot's own ring rides the hand that places it, as it will
    // show in play (even when switched off), so its reach reads at a glance.
    // The pouches have no ring; their magazine stand-in shows them.
    if (Placing())
    {
        if (PlacingSlot >= POUCH_SHARED || (Bridge.NativeValidMask & (1 << H)) == 0
            || (PlacingSlot == GRENADE_SLOT && H != GrenadeHand)) { HideRing(H); return; }
        G = RingGroup(PlacingSlot);
        Reach = RadiusFor(PlacingSlot);
        if (PlacingSlot == GRENADE_SLOT)
        {
            G = 4;
            if (Grenade() != None) Reach = Grenade().ChestGrabRadius();
        }
        ShowRing(H, Bridge.PalmPosition(H), Reach * 0.55 * Bridge.RingSize(G) / 100.0,
            Bridge.RingColor(G), Bridge.RingBrightness(G));
        return;
    }
    I = Hover[H];
    if (I >= 0 && I < SLOTS && !(H == 1 && Hover[0] == I))
    {
        G = RingGroup(I);
        if (!Bridge.RingOn(G)) { HideRing(H); return; }
        // Half the slot's reach at 100%.
        ShowRing(H, Positions[I], RadiusFor(I) * 0.55 * Bridge.RingSize(G) / 100.0, Bridge.RingColor(G), Bridge.RingBrightness(G));
        return;
    }
    // The grenade: its own reach test (VRChestGrenade.NearChestMask).
    Chest = Grenade();
    if (I < 0 && Chest != None && Bridge.RingOn(4) && (Chest.NearChestMask & (1 << H)) != 0
        && !(H == 1 && (Chest.NearChestMask & 1) != 0 && Hover[0] < 0))
    {
        ShowRing(H, Chest.SlotGrabPosition(), Chest.ChestGrabRadius() * 0.55 * Bridge.RingSize(4) / 100.0,
            Bridge.RingColor(4), Bridge.RingBrightness(4));
        return;
    }
    // A held syringe: where its trigger heals you, in the syringe slot's ring
    // style, at full brightness once the palm is in reach.
    R = Inventory.Registry.GetPrimary(H);
    if (I < 0 && R != None && R.Item != None && R.Item.IsA('KFWeap_Healer_Syringe'))
    {
        G = RingGroup(SYRINGE_SLOT);
        Reach = Inventory.Input.SelfHealRadius();
        ShowRing(H, Inventory.Input.SelfHealPoint(), Reach * 0.55 * Bridge.RingSize(G) / 100.0, Bridge.RingColor(G),
            VSize(Bridge.PalmPosition(H) - Inventory.Input.SelfHealPoint()) < Reach ? 100 : Bridge.RingBrightness(G));
        return;
    }
    HideRing(H);
}

// ---------------------------------------------------------------- pouch stand-in

// Placing a pouch shows a magazine at each palm: the held gun's, else any
// owned gun's (every loadout has the 9mm), from the belt props (VRAmmo_*).
function KFWeapon PouchPreviewGun()
{
    local KFWeapon W, Best;
    local VRWeaponRuntime R;
    local int H;
    for (H = 0; H < 2; ++H)
    {
        R = Inventory.Registry.GetPrimary(H);
        if (R != None && PouchPreviewMesh(R.Item) != None
            && (PlacingSlot == POUCH_SHARED || Bridge.OneHandedFirearm(R.Item))) return R.Item;
    }
    foreach Bridge.Human.InvManager.InventoryActors(class'KFWeapon', W)
    {
        if (PouchPreviewMesh(W) == None) continue;
        if (PlacingSlot != POUCH_SHARED && !Bridge.OneHandedFirearm(W)) continue;
        if (Best == None || W.IsA('KFWeap_Pistol_9mm')) Best = W;
    }
    return Best;
}

function StaticMesh PouchPreviewMesh(KFWeapon W)
{
    if (W == None || W.MySkelMesh == None || W.MySkelMesh.SkeletalMesh == None) return None;
    return StaticMesh(DynamicLoadObject("KF2VRHands.VRAmmo_" $ W.MySkelMesh.SkeletalMesh.Name, class'StaticMesh', true));
}

function HidePouchPreview()
{
    local int I;
    for (I = 0; I < 2; ++I) if (PouchPreview[I] != None) PouchPreview[I].SetHidden(true);
    for (I = 0; I < 3; ++I) if (PouchGhosts[I] != None) PouchGhosts[I].SetHidden(true);
}

function StaticMeshComponent NewPouchMesh()
{
    local StaticMeshComponent M;
    M = new(Bridge) class'StaticMeshComponent';
    M.SetAbsolute(true, true, true);
    M.SetActorCollision(false, false);
    M.SetTraceBlocking(false, false);
    M.CastShadow = false;
    M.bCastDynamicShadow = false;
    Bridge.AttachComponent(M);
    return M;
}

// A magazine stand-in, its bounds centred on At.
function ShowPouchMesh(StaticMeshComponent M, StaticMesh Mesh, MaterialInterface Surface, float Scale, vector At, rotator R)
{
    if (M.StaticMesh != Mesh) M.SetStaticMesh(Mesh);
    if (Surface != None) M.SetMaterial(0, Surface);
    M.SetScale(Scale);
    M.SetRotation(R);
    M.SetTranslation(At);
    M.ForceUpdate(true);
    // The prop's own origin is the gun's: centre its bounds on the point.
    M.SetTranslation(At + (At - M.Bounds.Origin));
    M.SetHidden(false);
    M.ForceUpdate(true);
}

function UpdatePouchPreview()
{
    local KFWeapon W;
    local StaticMesh Mesh;
    local MaterialInterface Surface;
    local int H, I, Magazine;
    local float Scale;
    local vector At;
    local quat Q;
    if (PlacingSlot < POUCH_SHARED) { HidePouchPreview(); return; }
    W = PouchPreviewGun();
    Mesh = PouchPreviewMesh(W);
    if (Mesh == None) { HidePouchPreview(); return; }
    Magazine = class'VRCylinderSession'.static.MagazineIndex(W.Class);
    Surface = W.MySkelMesh.GetMaterial(Magazine >= 0 ? class'VRReloadCatalog'.default.Profiles[Magazine].MaterialIndex : 0);
    Scale = MeshScale(W) * Bridge.PouchMagazineScale();
    for (H = 0; H < 2; ++H)
    {
        if ((Bridge.NativeValidMask & (1 << H)) == 0) { if (PouchPreview[H] != None) PouchPreview[H].SetHidden(true); continue; }
        if (PouchPreview[H] == None) PouchPreview[H] = NewPouchMesh();
        ShowPouchMesh(PouchPreview[H], Mesh, Surface, Scale * PlaceScale, Bridge.PalmPosition(H), HandRotation(H));
    }
    // The pouches already placed, as the hand held them when it put them down.
    for (I = 0; I < 3; ++I)
    {
        if (I + POUCH_SHARED == PlacingSlot || !Bridge.HolsterFitPlaced(I + POUCH_SHARED)
            || I + POUCH_SHARED >= Bridge.HolsterFitRotations.Length)
        { if (PouchGhosts[I] != None) PouchGhosts[I].SetHidden(true); continue; }
        if (PouchGhosts[I] == None) PouchGhosts[I] = NewPouchMesh();
        AnchorFrame(Bridge.HolsterFitAnchor(I + POUCH_SHARED), At, Q);
        ShowPouchMesh(PouchGhosts[I], Mesh, Surface, Scale * Bridge.HolsterFitScale(I + POUCH_SHARED, 1.0),
            At + QuatRotateVector(Q, Bridge.HolsterFitOffsets[I + POUCH_SHARED]),
            QuatToRotator(QuatProduct(Q, QuatFromRotator(Bridge.HolsterFitRotations[I + POUCH_SHARED]))));
    }
}

// ---------------------------------------------------------------- grip

// The holster under the hand, or the one it left a moment ago.
function int ActiveSlot(int Hand)
{
    if (Hand < 0 || Hand > 1) return -1;
    if (Hover[Hand] >= 0) return Hover[Hand];
    if (RecentHover[Hand] >= 0 && Now() <= RecentHoverUntil[Hand]) return RecentHover[Hand];
    return -1;
}

// PICKED PISTOLS TAKE HOLSTERS: a one-handed gun a selector drew into Hand
// becomes that hand's hip item (left hand the left hip), as if stowed there
// by hand (ManualHip), so a grenade throw or heal puts it back there.
function ClaimPicked(int Hand, KFWeapon W)
{
    if (!Bridge.bPickedPistolsTakeHolsters || Hand < 0 || Hand > 1 || W == None
        || KFWeap_DualBase(W) != None || (SlotMask(W) & ((1 << 2) | (1 << 3))) == 0) return;
    PickedClaim[Hand] = W; PickedClaimUntil[Hand] = Now() + 3.0;
}

function UpdatePickedClaims()
{
    local int H, I, Slot;
    local KFWeapon W;
    for (H = 0; H < 2; ++H)
    {
        W = PickedClaim[H];
        if (W == None) continue;
        if (Now() > PickedClaimUntil[H]) { PickedClaim[H] = None; continue; }
        Slot = H == 0 ? 2 : 3;
        if (!Compatible(Slot, W)) continue;
        PickedClaim[H] = None;
        for (I = 0; I < SLOTS; ++I) if (Items[I] == W) Items[I] = None;
        Items[Slot] = W;
        HipFamily[Slot - 2] = FamilyOf(W);
        if (ManualHip[3 - Slot] == W) ManualHip[3 - Slot] = None;
        ManualHip[Slot - 2] = W; ManualHipAt[Slot - 2] = Now(); ManualHipOut[Slot - 2] = 0;
        bReassign = true;
    }
}

// Puts a gun away into its holster; Items already maps every owned gun to the
// slot it hangs in, so releasing the hand is the whole stow.
function bool StowHeld(int Hand, int Slot)
{
    local VRWeaponRuntime R;
    local int I;
    R = Inventory.Registry.GetPrimary(Hand);
    if (R == None) return false;
    if (Slot >= 0 && Slot < SLOTS && !IsItemSlot(Slot) && Items[Slot] != R.Item)
    {
        for (I = 0; I < SLOTS; ++I) if (Items[I] == R.Item) Items[I] = None;
        Items[Slot] = R.Item;
        // A hip put to another use by hand forgets its old dual family.
        if (Slot == 2 || Slot == 3) HipFamily[Slot - 2] = FamilyOf(R.Item);
        // The slot it left may take another gun.
        bReassign = true;
    }
    if (Slot == 2 || Slot == 3)
    {
        if (ManualHip[3 - Slot] == R.Item) ManualHip[3 - Slot] = None;
        ManualHip[Slot - 2] = R.Item; ManualHipAt[Slot - 2] = Now(); ManualHipOut[Slot - 2] = 0;
    }
    return Inventory.ReleaseHand(Hand);
}

function RememberRestore(int Hand, KFWeapon W)
{
    PendingRestore[Hand] = W;
    PendingRestoreUntil[Hand] = Now() + 2.0;
}

function KFWeapon TakeRestore(int Hand)
{
    local KFWeapon W;
    W = (PendingRestore[Hand] != None && Now() <= PendingRestoreUntil[Hand]) ? PendingRestore[Hand] : None;
    PendingRestore[Hand] = None;
    return W;
}

function bool DrawFrom(int Hand, int Slot)
{
    // Each hip draws its own member of a stock dual pistol.
    if (KFWeap_DualBase(Items[Slot]) != None) return Inventory.Draw(Hand, Items[Slot], true, Slot == 2 ? 0 : 1);
    return Inventory.Draw(Hand, Items[Slot]);
}

// Called only for a fresh physical grip edge. Return true consumes the action,
// including refusal, so an unavailable slot never falls through to another grab.
function bool Grip(int Hand)
{
    local int Slot;
    local VRWeaponRuntime R;
    local KFWeapon Restore;
    Slot = ActiveSlot(Hand);
    if (Slot < 0 || Slot >= SLOTS) return false;
    R = Inventory.Registry.GetPrimary(Hand);
    if (IsItemSlot(Slot))
    {
        if (R != None && R.Item == Items[Slot]) { BeginReturn(Hand, false); return true; }
        if (!Available(Slot)) return true;
        // The gun in this hand goes to its holster as the item comes out
        // (Draw replaces and stows it); a support grip just lets go.
        Restore = (R != None && R.Item.Class != class'KFWeap_SMG_G18') ? R.Item : TakeRestore(Hand);
        if (DrawFrom(Hand, Slot))
        {
            TempItem[Hand] = Items[Slot]; TempRestore[Hand] = Restore; TempSlot[Hand] = Slot;
            TempDrawnAt[Hand] = Now(); TempReleasedAt[Hand] = -1; bTempThrown[Hand] = 0;
        }
        return true;
    }
    if (R != None)
    {
        // A support hand still on the gun lets go with it (ReleaseHand).
        if (!Compatible(Slot, R.Item) || R.Item.Class == class'KFWeap_SMG_G18') return true;
        StowHeld(Hand, Slot);
    }
    else if (Available(Slot)) DrawFrom(Hand, Slot);
    return true;
}

// Toggle grip: a fresh squeeze with a pocket item in the hand puts it back.
function bool TempGrip(int Hand)
{
    if (!bInitialized || Hand < 0 || Hand > 1 || !Bridge.bToggleGrip || TempItem[Hand] == None) return false;
    if (!HoldsTemp(Hand) || TempReleasedAt[Hand] >= 0) return false;
    BeginReturn(Hand, false);
    return true;
}

// The pocket slot an item lives in, or -1.
function int HomeOf(KFWeapon W)
{
    if (W == None) return -1;
    if (W == Items[SYRINGE_SLOT]) return SYRINGE_SLOT;
    if (W == Items[KNIFE_SLOT]) return KNIFE_SLOT;
    return -1;
}

// Starts a pocket item's way back from this hand: at its slot it is put away
// at once; anywhere else it is let go and comes back after ReturnDelay.
function ReturnFromHand(int Hand, KFWeapon W)
{
    local int Home;
    Home = HomeOf(W);
    if (Home < 0) return;
    if (TempItem[Hand] != W)
    {
        // Taken some other way (the wheel): it still goes home on release.
        TempItem[Hand] = W; TempRestore[Hand] = None; TempSlot[Hand] = Home;
        TempDrawnAt[Hand] = Now(); TempReleasedAt[Hand] = -1;
    }
    if (TempReleasedAt[Hand] < 0) BeginReturn(Hand, ActiveSlot(Hand) != Home);
}

// Hold grip: a pocket item goes home when its grip, once seen held, opens.
// Watched here because a melee item's release need not reach the gun-release
// paths (TakeRelease) at all. A wheel draw with the grip open waits for the
// first squeeze, as stock quick swaps do.
function WatchItemGrip(int Hand)
{
    local VRWeaponRuntime R;
    R = Inventory.Registry.GetPrimary(Hand);
    if (Bridge.bToggleGrip || R == None || HomeOf(R.Item) < 0) { GripWatched[Hand] = None; bGripSeen[Hand] = 0; return; }
    if (GripWatched[Hand] != R.Item) { GripWatched[Hand] = R.Item; bGripSeen[Hand] = 0; }
    if ((Bridge.NativeGripMask & (1 << Hand)) != 0) { bGripSeen[Hand] = 1; return; }
    if (bGripSeen[Hand] != 0 && Inventory.Input.GripReleased(Hand))
    {
        bGripSeen[Hand] = 0;
        ReturnFromHand(Hand, R.Item);
    }
}

// Hold grip mode: the gun is let go at (or just past) a holster that takes it.
// Stow it there instead of dropping it; false leaves the release alone. No
// speed limit: a quick flick to the shoulder and let go is the natural stow.
// A pocket item let go goes back to its slot; a gun let go at the syringe,
// the knife or the grenade goes to its holster so that hand can take them.
function bool TakeRelease(int Hand)
{
    local bool Done;
    local string Why;
    Done = StowOnRelease(Hand, Why);
    if (Hand >= 0 && Hand < 2) StowResult[Hand] = Why;
    return Done;
}

// TakeRelease itself; Why names the outcome for KF2VR_HOLSTER_STOW.
function bool StowOnRelease(int Hand, out string Why)
{
    local int Slot;
    local VRWeaponRuntime R;
    if (!bInitialized || Hand < 0 || Hand > 1) { Why = "not_ready"; return false; }
    R = Inventory.Registry.GetPrimary(Hand);
    if (R == None) { Why = "no_weapon"; return false; }
    if (R.Item.Class == class'KFWeap_SMG_G18') { Why = "g18"; return false; }
    if (HomeOf(R.Item) >= 0) { ReturnFromHand(Hand, R.Item); Why = "returned_item"; return true; }
    Slot = ActiveSlot(Hand);
    if (Slot >= 0 && !IsItemSlot(Slot))
    {
        if (!Compatible(Slot, R.Item)) { Why = "incompatible_slot_" $ Slot; return false; }
        if (StowHeld(Hand, Slot)) { Why = "stowed_slot_" $ Slot; return true; }
        Why = "release_refused_slot_" $ Slot;
        return false;
    }
    if (IsItemSlot(Slot) || (Grenade() != None && Grenade().InGrabZone(Hand)))
    {
        RememberRestore(Hand, R.Item);
        if (StowHeld(Hand, -1)) { Why = "stowed_for_item"; return true; }
        Why = "release_refused_item";
        return false;
    }
    Why = "no_slot";
    return false;
}

// KF2VR_HOLSTER_STOW: once per grip release of a hand holding a gun within
// twice a holster's reach: the hand, the gun, the active and nearest slot,
// the gun's slot mask, hover state, an open selector, and what TakeRelease
// answered ("not_called" when no release path asked, e.g. a selector open).
function WatchStowRelease(int H)
{
    local int Down, I, Near;
    local float D, Best;
    local VRWeaponRuntime R;
    Down = ((Bridge.NativeValidMask & (1 << H)) != 0 && (Bridge.NativeGripMask & (1 << H)) != 0) ? 1 : 0;
    if (StowNoteAt[H] > 0 && Now() >= StowNoteAt[H])
    {
        `log("KF2VR_HOLSTER_STOW hand=" $ H @ "result=" $ (StowResult[H] != "" ? StowResult[H] : "not_called")
            @ StowNote[H],,'KF2VR');
        StowNoteAt[H] = 0;
    }
    if (Down == 1) StowResult[H] = "";
    if (StowGripDown[H] == 1 && Down == 0 && StowNoteAt[H] <= 0
        && (Bridge.NativeValidMask & (1 << H)) != 0)
    {
        R = Inventory.Registry.GetPrimary(H);
        if (R != None && R.Item != None)
        {
            Near = -1; Best = 1000000;
            for (I = 0; I < SLOTS; ++I)
            {
                if (Anchor(I) == H + 1) continue;
                D = VSize(Bridge.PalmPosition(H) - Positions[I]);
                if (D < RadiusFor(I) * 2 && D < Best) { Best = D; Near = I; }
            }
            if (Near >= 0 || ActiveSlot(H) >= 0)
            {
                StowNote[H] = "weapon=" $ R.Item.Class.Name @ "slot=" $ ActiveSlot(H)
                    @ "nearest=" $ Near @ "dist=" $ (Near >= 0 ? Best : -1.0)
                    @ "radius=" $ (Near >= 0 ? RadiusFor(Near) : -1.0)
                    @ "slot_item=" $ ((Near >= 0 && Items[Near] != None) ? string(Items[Near].Class.Name) : "none")
                    @ "mask=" $ CompatibleMask(R.Item) @ "hover=" $ Hover[H]
                    @ "recent=" $ RecentHover[H] @ "hover_mask=" $ HoverMask[H]
                    @ "selector=" $ Inventory.Input.SelectorHoldsHand(H) @ "frozen=" $ Frozen()
                    @ "grip=" $ (Bridge.bToggleGrip ? "toggle" : "hold")
                    @ "support=" $ R.SupportHand @ "hips=" $ HipName(2) $ "," $ HipName(3);
                StowNoteAt[H] = Now() + 0.2;
            }
        }
    }
    StowGripDown[H] = Down;
}

// Toggle grip at the grenade with something in the hand: free it first (a
// gun goes to its holster, a support grip lets go), then take the grenade.
function bool GrenadeWithItem(int Hand)
{
    local VRChestGrenade G;
    local VRWeaponRuntime R;
    local KFWeapon Gun;
    G = Grenade();
    if (G == None || G.HoldingHand >= 0 || !G.HasVisibleSlot() || !G.InGrabZone(Hand)) return false;
    R = Inventory.Registry.GetPrimary(Hand);
    if (R != None && R.Item.Class != class'KFWeap_SMG_G18') Gun = R.Item;
    else if (Inventory.Registry.GetSupport(Hand) == None) return false;
    if (!Inventory.ReleaseHand(Hand)) return false;
    if (!G.TryGrab(Hand)) return true;
    if (Gun != None) { GrenadeRestore[Hand] = Gun; bSawGrenade[Hand] = 1; GrenadeRestoreUntil[Hand] = Now() + 30; }
    return true;
}

// ---------------------------------------------------------------- pocket items

function bool HoldsTemp(int Hand)
{
    local VRWeaponRuntime R;
    R = Inventory.Registry.GetPrimary(Hand);
    return R != None && R.Item == TempItem[Hand];
}

function BeginReturn(int Hand, bool bThrown)
{
    TempReleasedAt[Hand] = Now();
    bTempThrown[Hand] = byte(bThrown);
    bTempStopped[Hand] = 0;
}

function ForgetTemp(int Hand)
{
    TempItem[Hand] = None; TempRestore[Hand] = None; TempSlot[Hand] = -1; TempReleasedAt[Hand] = -1;
}

function bool RestoreGun(int Hand, KFWeapon W)
{
    local VRWeaponRuntime R;
    if (!Bridge.bHolsterRestoreGun || W == None || !Inventory.Registry.IsOwned(W)) return false;
    R = Inventory.Registry.FindItem(W);
    // A gun the other hand took meanwhile stays there.
    if (R != None && (R.PrimaryHand >= 0 || R.SupportHand >= 0)) return false;
    // Hold grip: the hand is open now, so the gun waits for its first squeeze.
    return Inventory.Draw(Hand, W, false, 0, !Bridge.bToggleGrip);
}

function PutBack(int Hand)
{
    local KFWeapon Previous;
    if (TempSlot[Hand] >= 0 && bTempThrown[Hand] != 0) ReturnAfter[TempSlot[Hand]] = Now() + ReturnDelay;
    Previous = TempRestore[Hand];
    ForgetTemp(Hand);
    if (!RestoreGun(Hand, Previous)) Inventory.ReleaseHand(Hand);
}

// Real seconds until the heal under way lands: stock pays it from a game-time
// firing timer (QuickHealFireTimer in a quick heal, RefireCheckTimer at the
// end of an ordinary heal), so Zed Time stretches it.
function float HealPaymentLeft(KFWeapon W)
{
    local float Left, Rate;
    if (W.IsTimerActive('QuickHealFireTimer')) Left = W.GetRemainingTimeForTimer('QuickHealFireTimer');
    else if (W.GetStateName() == 'WeaponHealing' && W.IsTimerActive('RefireCheckTimer'))
        Left = W.GetRemainingTimeForTimer('RefireCheckTimer');
    else return 0;
    Rate = FMax(Bridge.WorldInfo.TimeDilation * W.CustomTimeDilation, 0.05);
    return FMin(Left / Rate, 3.0) + 0.1;
}

// Whether a let-go pocket item can leave the hand now. Idle or sprinting it
// goes at once; a heal under way at the release is paid first, but a refire
// after it is not waited for; anything else (a slash) gets TempReturnWait.
function bool TempReady(int Hand, KFWeapon W)
{
    local name StateName;
    StateName = W.GetStateName();
    if (StateName == 'Active' || StateName == 'WeaponSprinting') return true;
    if (StateName == 'WeaponHealing' || StateName == 'WeaponQuickHeal')
        return Now() >= TempPaidBy[Hand]
            || !(W.IsTimerActive('QuickHealFireTimer') || W.IsTimerActive('RefireCheckTimer'));
    return Now() - TempReleasedAt[Hand] >= TempReturnWait || !W.IsTimerActive('RefireCheckTimer');
}

function UpdateTemp(int Hand)
{
    local KFWeapon W;
    local byte Mode;
    W = TempItem[Hand];
    if (W == None) return;
    if (!HoldsTemp(Hand))
    {
        // A networked draw may land a moment later; anything else is a swap.
        if (Now() - TempDrawnAt[Hand] > 1.0) ForgetTemp(Hand);
        return;
    }
    if (TempReleasedAt[Hand] < 0) return;
    if (bTempStopped[Hand] == 0)
    {
        // Letting go ends firing: what is under way still lands, nothing
        // refires after it (a held heal refired and kept the syringe bound).
        bTempStopped[Hand] = 1;
        for (Mode = 0; Mode < 3; ++Mode) if (W.PendingFire(Mode)) W.StopFire(Mode);
        TempPaidBy[Hand] = Now() + HealPaymentLeft(W);
    }
    // Let a heal or a slash already under way land before the item goes away.
    if (TempReady(Hand, W))
    {
        `log("KF2VR holsters: pocket item back" @ W.Class.Name @ "state=" $ W.GetStateName()
            @ "after" @ (Now() - TempReleasedAt[Hand]) $ "s",,'KF2VR');
        PutBack(Hand);
    }
}

// The gun put away for a grenade comes back once the grenade has left the hand.
function UpdateGrenadeRestore(int Hand)
{
    local VRChestGrenade G;
    local KFWeapon W;
    G = Grenade();
    if (G == None) return;
    if (PendingRestore[Hand] != None && G.HoldingHand == Hand)
    {
        GrenadeRestore[Hand] = TakeRestore(Hand);
        bSawGrenade[Hand] = byte(GrenadeRestore[Hand] != None);
        GrenadeRestoreUntil[Hand] = Now() + 30;
    }
    if (GrenadeRestore[Hand] == None) return;
    if (G.HoldingHand == Hand && Now() <= GrenadeRestoreUntil[Hand]) return;
    W = GrenadeRestore[Hand];
    GrenadeRestore[Hand] = None;
    if (bSawGrenade[Hand] != 0 && Inventory.Registry.GetPrimary(Hand) == None) RestoreGun(Hand, W);
    bSawGrenade[Hand] = 0;
}

function Shutdown()
{
    local int I;
    if (Placing()) EndPlacement(true);
    bReopenMenu = false;
    if (FitPanel != None) FitPanel.Destroy();
    for (I = 0; I < SLOTS; ++I) DropVisual(Visuals[I]);
    if (HoverRings[0] != None) Bridge.DetachComponent(HoverRings[0]);
    if (HoverRings[1] != None) Bridge.DetachComponent(HoverRings[1]);
    DropVisual(PlaceVisuals[0]); DropVisual(PlaceVisuals[1]);
    if (PouchPreview[0] != None) Bridge.DetachComponent(PouchPreview[0]);
    if (PouchPreview[1] != None) Bridge.DetachComponent(PouchPreview[1]);
    for (I = 0; I < 3; ++I) if (PouchGhosts[I] != None) Bridge.DetachComponent(PouchGhosts[I]);
    Inventory = None; Bridge = None;
}

defaultproperties
{
    // Body frame, UU = cm, from the neck pivot 15 below the eyes. Over-the-
    // shoulder long guns keep their old level-head place; sidearms sit at the
    // front of the hips, higher and closer in than Arizona Sunshine 2's
    // (+/-38, -55, +9), which played low and wide. The syringe and the knife
    // ride the upper chest either side of the grenade. HOLSTER FIT places each.
    DefaultOffsets(0)=(X=0,Y=-20,Z=-2)
    DefaultOffsets(1)=(X=0,Y=20,Z=-2)
    DefaultOffsets(2)=(X=8,Y=-28,Z=-46)
    DefaultOffsets(3)=(X=8,Y=28,Z=-46)
    // About 12 UU from the default grenade (10.5, 9.5, 6 off a pivot 38 below
    // the head), so the knife and grenade zones (11 and 12) barely touch.
    DefaultOffsets(4)=(X=11,Y=-18,Z=-10)
    DefaultOffsets(5)=(X=11,Y=20,Z=-10)
    // First-person models are authored for a near camera; the small pocket
    // items read oversized at the chest, so they hang a little smaller.
    FillOrder(0)=1
    FillOrder(1)=0
    FillOrder(2)=2
    FillOrder(3)=3
    FillOrder(4)=4
    FillOrder(5)=5
    DefaultScales(0)=1.0
    DefaultScales(1)=1.0
    DefaultScales(2)=1.0
    DefaultScales(3)=1.0
    DefaultScales(4)=0.75
    DefaultScales(5)=0.75
    NominalClassNames(0)="KFGameContent.KFWeap_AssaultRifle_AR15"
    NominalClassNames(1)="KFGameContent.KFWeap_AssaultRifle_AR15"
    NominalClassNames(2)="KFGameContent.KFWeap_Pistol_9mm"
    NominalClassNames(3)="KFGameContent.KFWeap_Pistol_9mm"
    NominalClassNames(4)="KFGameContent.KFWeap_Healer_Syringe"
    NominalClassNames(5)="KFGameContent.KFWeap_Knife_Commando"
    // Long guns hang behind the shoulders, muzzle up and back, the top of the
    // gun facing away from the body; sidearms hang at the hips, muzzle down,
    // the top of the slide facing forward; the syringe hangs needle down and
    // the knife blade down, handle up in reach.
    BoreDirection(0)=(X=-0.35,Y=0,Z=1)
    BoreDirection(1)=(X=-0.35,Y=0,Z=1)
    BoreDirection(2)=(X=0.2,Y=0,Z=-1)
    BoreDirection(3)=(X=0.2,Y=0,Z=-1)
    BoreDirection(4)=(X=0,Y=0,Z=-1)
    BoreDirection(5)=(X=0,Y=0,Z=-1)
    TopDirection(0)=(X=-1,Y=0,Z=0)
    TopDirection(1)=(X=-1,Y=0,Z=0)
    TopDirection(2)=(X=1,Y=0,Z=0)
    TopDirection(3)=(X=1,Y=0,Z=0)
    TopDirection(4)=(X=1,Y=0,Z=0)
    TopDirection(5)=(X=1,Y=0,Z=0)
    VisualShift(0)=(X=-12,Y=0,Z=-8)
    VisualShift(1)=(X=-12,Y=0,Z=-8)
    VisualShift(2)=(X=0,Y=-3,Z=-6)
    VisualShift(3)=(X=0,Y=3,Z=-6)
    SnapInterval=0.25
    SlotRadius=20.0
    ItemSlotRadius=11.0
    HoverGrace=0.3
    ReturnDelay=3.0
    TempReturnWait=0.5
    ForearmSnapRadius=18.0
    PouchCentreSnap=4.0
    // The VR menu's red (VRHandSelector.Red 188,38,34) first.
    RingPalette(0)=(R=0.50,G=0.019,B=0.016,A=1.0)
    RingPalette(1)=(R=0.0,G=0.65,B=0.55,A=1.0)
    RingPalette(2)=(R=0.05,G=0.25,B=1.0,A=1.0)
    RingPalette(3)=(R=0.1,G=0.8,B=0.1,A=1.0)
    RingPalette(4)=(R=0.9,G=0.75,B=0.0,A=1.0)
    RingPalette(5)=(R=1.0,G=0.3,B=0.0,A=1.0)
    RingPalette(6)=(R=0.55,G=0.1,B=0.9,A=1.0)
    RingPalette(7)=(R=0.9,G=0.9,B=0.9,A=1.0)
    RingPaletteNames(0)="RED"
    RingPaletteNames(1)="TURQUOISE"
    RingPaletteNames(2)="BLUE"
    RingPaletteNames(3)="GREEN"
    RingPaletteNames(4)="YELLOW"
    RingPaletteNames(5)="ORANGE"
    RingPaletteNames(6)="PURPLE"
    RingPaletteNames(7)="WHITE"
}
