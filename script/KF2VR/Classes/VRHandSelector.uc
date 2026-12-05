// Small per-hand world surface. Its contents are read from the exact selected
// inventory actor; it never grants, clones, equips or changes an item itself.
class VRHandSelector extends Actor;

var VRDualHandInput InputOwner;
var int Hand;
var StaticMeshComponent Surface;
var ScriptedTexture Display;
// The panel is laid out on a 768-unit canvas and rendered at DisplaySize
// pixels: PixelScale pixels per layout unit, applied by every drawing helper, so
// weapon icons and text land near their native resolution (the bigger grid
// magnified a 768 texture into blur). Redrawn only when its content changes.
const DisplaySize = 1536;
var float PixelScale;
var MaterialInstanceConstant DisplayMaterial;
var bool bDrawn, bPresented;
var float LastPlacement;
var string ContentKey, WeaponLabel, DetailLabel, HintLabel;
var int ChoiceIndex, ChoiceCount;
var color Ink, Muted, Red, Backing;
struct SelectorChoice
{
    var KFWeapon Item, SecondItem;
    var VRWeaponPair CombinedPair;
    var int StockMember;
};
var array<SelectorChoice> Choices;
var int Page, HoverHand, HoverRow;
var bool bUtilities;
var int MenuPage; // 0 weapons, 1 fit, 2 player/HUD, 3 UI, 4 practice, 5 armory
var int ArmoryIndex;
var vector AnchorOffset, AxisRight, AxisUp, AxisForward;
var rotator AnchorRotation;
var vector OpeningHandPosition, OpeningAim;
var float CursorX, CursorY, LastCursorTime;
var bool bSteppedAside;
// Stencil look and motion: spray masks tinted by the Canvas (KF2VRHands
// VRHorzineWheelSpray, from tools/generate_wheel_spray.py), an open burst, a
// hover pop and a collapse into the hand on commit, all on real time.
var Texture2D SprayTexture;
var float OpenTime, HoverTime, CollapseStart, LastOpacity;
var bool bAnimating;
var int IconDiagnosticFrames;
var rotator SlashRotation;
var color HandInk, SlashRed, HealCharge, AmmoLow;
// Ten 36-degree sectors at most: OPEN HAND, TOOLS and eight carried items, or
// seven plus a fixed NEXT sector when the inventory needs a second page.
const MaxSectors = 10;
// Radial rows above any weapon row.
const UtilitiesRow = 20;
const PreviousPageRow = 21;
const NextPageRow = 22;
// Wheel cursor (UU in the wheel plane). A change of pointing direction counts
// as a hand movement at this lever, so wrist tilt and arm travel add together.
const AimLever = 40.0;
const DeadZoneEnter = 7.0;
const DeadZoneExit = 4.5;
const CursorLimit = 90.0;
const CursorSmoothing = 0.035;
// Icon ring radius in the 768 px wheel texture, and the motion timings.
const WheelRadius = 256.0;
const OpenSeconds = 0.2;
const BurstSeconds = 0.4;
const PopSeconds = 0.14;
const CollapseSeconds = 0.14;
// The wheel unwinds 50 degrees of roll (UU) as it flies out of the hand.
const OpenSpin = 9102.0;
// KFWeapon.EInventoryGroup
const GroupEquipment = 3;

// Square grid, the default selector (VRHandsBridge.bClassicWeaponWheel keeps
// the wheel above). Each open hand aims a ray from its controller at the panel
// plane; the square it hits is that hand's choice and its trigger puts it into
// that same hand. Y and B together share one panel with both rays live.
struct GridCell
{
    var int Kind;      // GridWeapon, GridOpenHand, GridTool, GridSettings
    var int Choice;    // Choices index, tool id or calibration MenuPage
    var int Partner;   // the identical second pistol's Choices index, or -1
    var VRWeaponPair Pair; // the converted pair both pistols belong to
};
var array<GridCell> Cells;
var int GridPage;
// Per ray hand: hovered slot on this page (-1 none, NextSlot for paging), the
// half of a split pistol square (0 whole, 1 pair, 2 single), whether the ray
// is on the panel, and the smoothed panel hit in texture pixels.
var int GridHover[2], GridHalf[2], GridOnPanel[2];
var float GridX[2], GridY[2], GridRayTime[2], GridHoverTime[2];
var int CollapseHand;
// The hand whose grip is confirming right now (hold-grip mode), else -1.
var int GripConfirmHand;
var StaticMeshComponent RayBeamLeft, RayBeamRight;
var ScriptedTexture RayTexture;
var MaterialInstanceConstant RayMaterial;
var bool bRayDrawn;
const GridWeapon = 0;
const GridOpenHand = 1;
const GridTool = 2;
const GridSettings = 3;
const GridColumns = 5;
const GridRows = 4;
const GridLeft = 14.0;
const GridTop = 84.0;
const CellSize = 148.0;
// Pixels a ray must travel into a neighbouring square (or across a pistol
// square's diagonal, as a share of its size) before the choice changes.
const CellHysteresis = 12.0;
const DiagonalHysteresis = 0.08;
const NextSlot = -2;
const ToolDrop = 0;
const ToolDosh = 1;
const ToolShare = 2;
const ToolMic = 3;
// CommitGrid results: stay open, close this hand's menu (a shared menu stays
// open for the other hand), close the whole menu.
const GridKeep = 0;
const GridCloseHand = 1;
const GridCloseAll = 2;
// Ray beam thickness in UU; the beam is the same unlit decal material on the
// engine cube (256 UU) as the panel itself.
const BeamWidth = 0.35;

function bool Selectable(KFWeapon W)
{
    local VRWeaponPair Pair;
    if (!InputOwner.Inventory.Registry.IsOwned(W)) return false;
    foreach WorldInfo.AllActors(class'VRWeaponPair', Pair)
        if (Pair.PairState == 2 && Pair.StockItem == W) return false;
    // The welder comes from the door prompt, never the wheel.
    if (W.IsA('KFWeap_Welder')) return false;
    return InputOwner.Bridge.Supported(W)
        || class'VRWeaponPair'.static.MemberClassFor(KFWeap_DualBase(W)) != None;
}

function bool Paged() { return Choices.Length > MaxSectors - 2; }
function int WeaponsPerPage() { return Paged() ? MaxSectors - 3 : MaxSectors - 2; }
function int WeaponRows() { return Min(WeaponsPerPage(), Max(0, Choices.Length - Page * WeaponsPerPage())); }
function int PageCount() { return Max(1, (Choices.Length + WeaponsPerPage() - 1) / WeaponsPerPage()); }
// A paged wheel keeps all ten sectors on every page, so OPEN HAND, NEXT and
// TOOLS never move and a short last page leaves its spare sectors empty.
function int RadialCount() { return bUtilities ? ((class'VRWorldWeaponPolicy'.static.Enabled() && InputOwner.Bridge.bWorldWeaponDrops) ? 5 : 4) : (Paged() ? MaxSectors : WeaponRows() + 2); }

function int SectorRow(int Sector)
{
    if (bUtilities) return Sector;
    if (Sector <= (Paged() ? WeaponsPerPage() : WeaponRows())) return Sector;
    if (Paged() && Sector == WeaponsPerPage() + 1) return NextPageRow;
    return UtilitiesRow;
}

function int RowSector(int Row)
{
    if (bUtilities) return Row;
    if (Row == NextPageRow) return WeaponsPerPage() + 1;
    if (Row == UtilitiesRow) return RadialCount() - 1;
    return Row;
}

// KF2's own inventory groups order the wheel, so a normal loadout's bought and
// perk weapons fill the first page. The backup knife/9mm and equipment follow,
// as stock gamepad cycling also passes over them. SelectorFavorites lead.
function int ChoiceRank(KFWeapon W)
{
    local VRWeaponPair Pair;
    local int Favorite;
    Favorite = InputOwner.Bridge.SelectorFavorites.Find(W.Class.Name);
    if (Favorite >= 0) return Favorite - 100;
    Pair = class'VRWeaponPair'.static.ForMember(W);
    if (Pair != None && Pair.StockItem != None) W = Pair.StockItem;
    if (int(W.InventoryGroup) >= GroupEquipment) return 4;
    if (W.bIsBackupWeapon) return 3;
    return int(W.InventoryGroup);
}

// Each paid pistol has its own sector and exact actor identity. An unsplit
// stock dual is represented twice until the existing conversion finishes.
function AddChoice(KFWeapon W, optional VRWeaponPair Combined, optional int StockMember)
{
    local SelectorChoice Choice;
    local int I;
    if (!Selectable(W)) return;
    if (Combined != None) return;
    for (I = 0; I < Choices.Length; ++I)
        if (Choices[I].Item == W && Choices[I].StockMember == StockMember) return;
    Choice.Item = W; Choice.StockMember = StockMember;
    Choices.AddItem(Choice);
    if (!W.WeaponContentLoaded) W.Class.static.TriggerAsyncContentLoad(W.Class);
    if (StockMember == 0 && KFWeap_DualBase(W) != None
        && class'VRWeaponPair'.static.MemberClassFor(KFWeap_DualBase(W)) != None)
        AddChoice(W, None, 1);
}

// Purchases finish on authority when the trader closes and may reach a remote
// inventory while its wheel is already open. Preserve existing slot order but
// append newly replicated weapons instead of requiring the wheel to be closed
// and reopened before they can appear. A stable sort by rank then keeps
// acquisition order within each group.
function RefreshChoices()
{
    local KFWeapon W;
    local VRWeaponPair Pair;
    local SelectorChoice Choice;
    local int I, J, Rank;
    local array<SelectorChoice> PreviousChoices;
    local array<int> Ranks;
    PreviousChoices = Choices;
    Choices.Length = 0;
    for (I = 0; I < PreviousChoices.Length; ++I)
        AddChoice(PreviousChoices[I].Item, PreviousChoices[I].CombinedPair, PreviousChoices[I].StockMember);
    foreach InputOwner.Inventory.Registry.Human.InvManager.InventoryActors(class'KFWeapon', W)
        AddChoice(W);
    foreach WorldInfo.AllActors(class'VRWeaponPair', Pair)
        if (Pair.PairState == 2)
        {
            AddChoice(Pair.Members[0]);
            AddChoice(Pair.Members[1]);
        }
    Ranks.Length = Choices.Length;
    for (I = 0; I < Choices.Length; ++I) Ranks[I] = ChoiceRank(Choices[I].Item);
    for (I = 1; I < Choices.Length; ++I)
    {
        Choice = Choices[I]; Rank = Ranks[I];
        for (J = I; J > 0 && Ranks[J - 1] > Rank; --J)
        { Choices[J] = Choices[J - 1]; Ranks[J] = Ranks[J - 1]; }
        Choices[J] = Choice; Ranks[J] = Rank;
    }
    Page = Clamp(Page, 0, PageCount() - 1);
}

simulated function bool InitializeSelector(VRDualHandInput NewOwner, int HandIndex)
{
    local Material ParentMaterial;
    local Texture ExistingTexture;
    local LinearColor White;
    if (NewOwner == None || HandIndex < 0 || HandIndex > 1) return false;
    InputOwner = NewOwner;
    Hand = HandIndex;
    ParentMaterial = Material(DynamicLoadObject("ENV_Sanitarium_MAT.ENV_Sanitarium__Emmisive_Translucent_Decal", class'Material', true));
    if (ParentMaterial == None || ParentMaterial.LightingModel != MLM_Unlit
        || ParentMaterial.BlendMode != BLEND_Translucent || ParentMaterial.bDisableDepthTest
        || !ParentMaterial.GetTextureParameterValue('Texture_D', ExistingTexture)) return false;
    Display = ScriptedTexture(class'ScriptedTexture'.static.Create(DisplaySize, DisplaySize, PF_A8R8G8B8, MakeLinearColor(0,0,0,0)));
    if (Display == None) return false;
    Display.TargetGamma = 1.0;
    Display.bNeedsTwoCopies = true;
    Display.Render = RenderDisplay;
    DisplayMaterial = new(self) class'MaterialInstanceConstant';
    DisplayMaterial.SetParent(ParentMaterial);
    DisplayMaterial.SetTextureParameterValue('Texture_D', Display);
    White = MakeLinearColor(1,1,1,1);
    DisplayMaterial.SetVectorParameterValue('Vector_Glow_Color', White);
    DisplayMaterial.SetScalarParameterValue('Scalar_Glow_Intensity', 0.24);
    DisplayMaterial.SetScalarParameterValue('Scalar_Opacity', 1.0);
    Surface.SetMaterial(0, DisplayMaterial);
    Surface.SetAbsolute(true, true, true);
    SetCollisionType(COLLIDE_NoCollision);
    SetCollision(false, false);
    Surface.SetActorCollision(false, false, false);
    Surface.SetTraceBlocking(false, false);
    Surface.SetBlockRigidBody(false);
    SprayTexture = Texture2D(DynamicLoadObject("KF2VRHands.VRHorzineWheelSpray", class'Texture2D', true));
    // The grid's pointing beams: a solid red tile on the panel's own material.
    // Without it the panel still shows each ray's dot.
    RayTexture = ScriptedTexture(class'ScriptedTexture'.static.Create(16, 16, PF_A8R8G8B8, MakeLinearColor(0,0,0,0)));
    if (RayTexture != None)
    {
        RayTexture.TargetGamma = 1.0;
        RayTexture.Render = RenderRayTexture;
        RayTexture.bNeedsUpdate = true;
        RayMaterial = new(self) class'MaterialInstanceConstant';
        RayMaterial.SetParent(ParentMaterial);
        RayMaterial.SetTextureParameterValue('Texture_D', RayTexture);
        RayMaterial.SetVectorParameterValue('Vector_Glow_Color', White);
        RayMaterial.SetScalarParameterValue('Scalar_Glow_Intensity', 0.5);
        RayMaterial.SetScalarParameterValue('Scalar_Opacity', 0.85);
        InitializeBeam(RayBeamLeft);
        InitializeBeam(RayBeamRight);
    }
    return true;
}

simulated function InitializeBeam(StaticMeshComponent Beam)
{
    if (Beam == None) return;
    Beam.SetMaterial(0, RayMaterial);
    Beam.SetAbsolute(true, true, true);
    Beam.SetActorCollision(false, false, false);
    Beam.SetTraceBlocking(false, false);
    Beam.SetBlockRigidBody(false);
    Beam.SetHidden(true);
}

simulated function RenderRayTexture(Canvas C)
{
    if (C == None) return;
    PixelScale = 1.0; // its own 16 px canvas; RenderDisplay sets the panel's again
    Box(C, 0, 0, 16, 16, MakeColor(SlashRed.R, SlashRed.G, SlashRed.B, 255));
    bRayDrawn = true;
}

// Stable slots use exact owned actors in rank, then acquisition, order.
function OpenSelection()
{
    InputOwner.SelectionMessage[Hand] = "";
    RefreshChoices();
    OpeningHandPosition = InputOwner.Bridge.Hands[Hand].Position - InputOwner.Bridge.Human.Location;
    OpeningAim = RawAim();
    CursorX = 0; CursorY = 0; LastCursorTime = 0;
    AnchorRotation = InputOwner.Bridge.PC.Rotation;
    AnchorRotation.Pitch = 0; AnchorRotation.Roll = 0;
    GetAxes(AnchorRotation, AxisForward, AxisRight, AxisUp);
    // Freeze at a readable distance outside the weapon's working space.
    // Locomotion carries the anchor; hand tremor and head turns do not.
    // The 72 UU face sits below eye level and near the centre line, so it is
    // read with a natural downward glance: the old +5 up / 38 aside put its top
    // edge 27 degrees above the eyes and made each wheel a head turn. It only
    // steps aside when the other hand's wheel is already open beside it.
    AnchorOffset = InputOwner.Bridge.HeadPosition - InputOwner.Bridge.Human.Location
        + AxisForward * 80 + AxisUp * -20
        + AxisRight * (Hand == 0 ? -12 : 12);
    bSteppedAside = false;
    // With the grid, a hand opening while the other hand's grid is open joins
    // it (see VRDualHandInput.SharedGrid) instead of opening a second panel.
    if (InputOwner.IsSelectorOpen(1 - Hand) && InputOwner.GridMode()
        && InputOwner.Selectors[1 - Hand] != None && InputOwner.Selectors[1 - Hand].MenuPage == 0)
        InputOwner.GridHost = 1 - Hand;
    else
    {
        InputOwner.GridHost = Hand;
        if (InputOwner.IsSelectorOpen(1 - Hand))
        {
            StepAside();
            if (InputOwner.Selectors[1 - Hand] != None) InputOwner.Selectors[1 - Hand].StepAside();
        }
    }
    MenuPage = 0; Page = Clamp(Page, 0, PageCount() - 1); bUtilities = false; HoverHand = -1; HoverRow = -1;
    OpenTime = WorldInfo.RealTimeSeconds; HoverTime = 0; CollapseStart = 0; CollapseHand = -1;
    ResetRay(0); ResetRay(1);
    InputOwner.GridPickedMask = 0;
    GripConfirmHand = -1;
    InputOwner.InputState[Hand].bSelectorGripArmed = false;
    InputOwner.Grenade.Pulse(Hand, 0.16, 0.03);
    if (UsesGrid())
    {
        // Joining a grid the other hand already has open: that panel becomes
        // one shared menu with this hand's ray live on it.
        if (InputOwner.SharedGrid() && InputOwner.GridHost != Hand && InputOwner.Selectors[InputOwner.GridHost] != None)
            InputOwner.Selectors[InputOwner.GridHost].ResetRay(Hand);
        ReadGrid(Hand, false);
    }
    else ReadSelection();
}

// Two open wheels sit side by side, each moved out to 38 UU from the centre.
function StepAside()
{
    if (bSteppedAside) return;
    bSteppedAside = true;
    AnchorOffset += AxisRight * (Hand == 0 ? -26 : 26);
}

function int ChoiceForRow(int Row)
{
    local int Index;
    Index = Page * WeaponsPerPage() + Row - 1;
    return (Row >= 1 && Row <= WeaponRows() && Index >= 0 && Index < Choices.Length) ? Index : -1;
}

function VRWeaponPair RowPair(int Row)
{
    local int Index;
    if (bUtilities || MenuPage != 0) return None;
    Index = ChoiceForRow(Row);
    return Index >= 0 ? Choices[Index].CombinedPair : None;
}

function Texture2D RowIcon(int Row, KFWeapon W)
{
    local VRWeaponPair Pair;
    local KFWeap_DualBase Dual;
    Pair = RowPair(Row);
    if (Pair != None && Pair.StockItem != None) return Pair.StockItem.WeaponSelectTexture;
    Dual = KFWeap_DualBase(W);
    if (Dual != None && Dual.SingleClass != None) return Dual.SingleClass.default.WeaponSelectTexture;
    return W != None ? W.WeaponSelectTexture : None;
}

function KFWeapon RowItem(int Row)
{
    local int Index;
    local KFWeapon W;
    local VRWeaponPair Pair;
    Index = ChoiceForRow(Row);
    if (Index < 0) return None;
    W = Choices[Index].Item;
    if (Choices[Index].CombinedPair != None)
    {
        Pair = Choices[Index].CombinedPair;
        if (Pair.PairState != 2 || Pair.Members[0] != W || Pair.Members[1] != Choices[Index].SecondItem) return None;
        return Selectable(W) ? W : None;
    }
    // Never silently substitute the other pistol when this one is occupied.
    return Selectable(W) ? W : None;
}

function bool Available(KFWeapon W, int TargetHand)
{
    local VRWeaponRuntime R;
    if (!Selectable(W)) return false;
    R = InputOwner.Inventory.Registry.FindItem(W);
    return R == None || (R.PrimaryHand < 0 && R.SupportHand < 0) || R.PrimaryHand == TargetHand;
}

function string LocationLabel(KFWeapon W)
{
    local VRWeaponRuntime R;
    local VRWorldDropGun Prop;
    local VRLocalWeaponDrops LocalDrops;
    local int I;
    if (W == None) return "";
    R = InputOwner.Inventory.Registry.FindItem(W);
    if (R == None) return "";
    if (R.PrimaryHand >= 0 || R.SupportHand >= 0) return "HELD";
    if (R.WorldDropped != 0)
    {
        foreach WorldInfo.DynamicActors(class'VRWorldDropGun', Prop)
            if (Prop.OwnedWeapon == W && !Prop.bDeleteMe)
                return (Prop.bGrounded && !Prop.bReturning) ? "GROUND" : "OUT";
        return "OUT";
    }
    LocalDrops = InputOwner.Inventory.LocalDrops;
    if (LocalDrops != None)
        for (I = 0; I < LocalDrops.Drops.Length; ++I)
            if (LocalDrops.Drops[I].Runtime == R)
                return (LocalDrops.Drops[I].bResting && !LocalDrops.Drops[I].bReturning) ? "GROUND" : "OUT";
    return "";
}

function string RowLabel(int TargetHand, int Row)
{
    local KFWeapon W;
    local VRWeaponPair Pair;
    if (MenuPage != 0) return InputOwner.Bridge.CalibrationPanel.Label(self, TargetHand, Row);
    // Only what has no other home. The flashlight is the temple press, fire
    // mode the X / A hold, reload the X / A tap; calibration and practice live
    // in the VR menu (PRACTICE AND TOOLS, VR SETTINGS > CALIBRATION).
    if (bUtilities)
    {
        switch (Row)
        {
        case 0: return DropLabel();
        case 1: return InputOwner.HasDosh() ? "DROP DOSH" : "DROP DOSH: NONE";
        case 2:
            if ((class'VRWorldWeaponPolicy'.static.Enabled() && InputOwner.Bridge.bWorldWeaponDrops))
                return "SHARE GEAR: " $ (InputOwner.Bridge.bAllowOtherWeaponPickup ? "ON" : "OFF");
            return "MIC: " $ class'VRPlayerAudio'.static.MicLabel();
        case 3:
            if (class'VRWorldWeaponPolicy'.static.Enabled() && InputOwner.Bridge.bWorldWeaponDrops)
                return "MIC: " $ class'VRPlayerAudio'.static.MicLabel();
            return "BACK";
        default: return "BACK";
        }
    }
    if (Row == 0) return "OPEN HAND";
    if (Row == UtilitiesRow) return "TOOLS";
    if (Row == PreviousPageRow) return "PREVIOUS PAGE";
    if (Row == NextPageRow) return "NEXT PAGE (" $ ((Page + 1) % PageCount() + 1) $ " OF " $ PageCount() $ ")";
    W = RowItem(Row);
    Pair = RowPair(Row);
    if (Pair != None && Pair.StockItem != None) return "PAIR:" @ Pair.StockItem.GetHumanReadableName();
    if (W == None || !InputOwner.Inventory.Registry.IsOwned(W)) return "--";
    if (!Available(W, TargetHand)) return "OCCUPIED:" @ W.GetHumanReadableName();
    Pair = class'VRWeaponPair'.static.ForMember(W);
    if (Pair != None && Pair.StockItem != None) return Pair.StockItem.SingleClass.default.ItemName;
    return W.GetHumanReadableName();
}

// Rare, so it lives under the + sector rather than on the main wheel.
function string DropLabel()
{
    local KFWeapon W;
    W = InputOwner.DroppableWeapon(Hand);
    if (W != None) return "DROP" @ W.GetHumanReadableName();
    return "DROP: NOTHING DROPPABLE";
}

// Raw controller pointing direction. The held item's firearm aim correction is
// left out so a draw by the other hand cannot shift this wheel's cursor.
function vector RawAim()
{
    return vector(Hand == 0 ? InputOwner.Bridge.LeftRotation : InputOwner.Bridge.RightRotation);
}

// One cursor in the wheel plane, relative to the opening pose: hand travel
// plus the change in pointing direction at AimLever. Only its direction picks
// a sector; its length only has to clear the dead zone. Lightly smoothed in
// real time (Zed Time included) so tremor cannot step across a boundary.
function UpdateCursor()
{
    local vector Delta, Aim;
    local float Now, Alpha, X, Y;
    Now = WorldInfo.RealTimeSeconds;
    Delta = InputOwner.Bridge.Hands[Hand].Position - (InputOwner.Bridge.Human.Location + OpeningHandPosition);
    Aim = (RawAim() - OpeningAim) * AimLever;
    X = (Delta + Aim) dot AxisRight; Y = (Delta + Aim) dot AxisUp;
    Alpha = LastCursorTime > 0 ? 1.0 - Exp(-FMax(0, Now - LastCursorTime) / CursorSmoothing) : 1.0;
    CursorX += (X - CursorX) * Alpha; CursorY += (Y - CursorY) * Alpha;
    LastCursorTime = Now;
}

function bool RowSelectable(int Row)
{
    if (bUtilities || Row == 0 || Row >= UtilitiesRow) return true;
    return Row <= WeaponRows();
}

// Selection is sampled only on the simulation tick; render placement is read-only.
// bHoldCursor keeps the cursor still while the trigger is being squeezed.
function ReadSelection(optional bool bHoldCursor)
{
    local vector Delta;
    local float X, Y, Depth, Angle, Radius, Sector, Distance;
    local int OldHand, OldRow, Slot, I, Row;
    local bool bWasHovering;
    local string NewKey;
    local KFWeapon W;
    local VRWeaponPair Pair;
    local Texture2D Icon;
    // Freeze row identities along with the cursor during confirmation. A
    // disappearing combined pair must not turn this pull into another item.
    if (!bHoldCursor) RefreshChoices();
    OldHand = HoverHand; OldRow = HoverRow;
    Delta = InputOwner.Bridge.Hands[Hand].Position - (InputOwner.Bridge.Human.Location + OpeningHandPosition);
    X = Delta dot AxisRight; Y = Delta dot AxisUp; Depth = Delta dot AxisForward;
    HoverHand = -1; HoverRow = -1;
    if (MenuPage == 0)
    {
        // The controller is the only selector (headset playtest 2026-09-26:
        // a second, stick-tilt method made the wheel unpredictable). Moving
        // and pointing the controller drive one cursor measured from its
        // opening pose, never from the distant rendered wheel. Every sector
        // is an equal wedge from the centre out, with no outer limit and no
        // depth limit, so reaching toward the wheel keeps the choice. Back
        // inside the dead zone nothing is highlighted and the trigger cancels.
        if (!bHoldCursor) UpdateCursor();
        Radius = Sqrt(CursorX*CursorX + CursorY*CursorY);
        bWasHovering = OldHand == Hand && OldRow >= 0;
        if (Radius >= (bWasHovering ? DeadZoneExit : DeadZoneEnter) && Radius <= CursorLimit)
        {
            Angle = Atan2(CursorX, CursorY);
            if (Angle < 0) Angle += 2 * Pi;
            Sector = 2 * Pi / RadialCount();
            Slot = int((Angle + Sector * 0.5) / Sector) % RadialCount();
            // Keep the current sector until the cursor is a quarter sector
            // (at most ten degrees) inside its neighbour.
            if (bWasHovering)
            {
                Distance = Abs(Angle - RowSector(OldRow) * Sector);
                if (Distance > Pi) Distance = 2 * Pi - Distance;
                if (Distance < Sector * 0.5 + FMin(Sector * 0.25, 0.1745)) Slot = RowSector(OldRow);
            }
            Row = SectorRow(Slot);
            if (RowSelectable(Row)) { HoverHand = Hand; HoverRow = Row; }
        }
    }
    else if (Abs(X) >= 4 && Abs(X) <= 28 && Abs(Y) < 24 && Abs(Depth) <= 30)
    {
        HoverHand = X < 0 ? 0 : 1;
        HoverRow = Clamp(int((24 - Y) / 8), 0, 5);
        if (RowLabel(HoverHand, HoverRow) == "") { HoverHand = -1; HoverRow = -1; }
    }
    WeaponLabel = ""; DetailLabel = "";
    if (HoverHand >= 0)
    {
        WeaponLabel = RowLabel(HoverHand, HoverRow);
        W = RowItem(HoverRow);
        Pair = RowPair(HoverRow);
        if (MenuPage == 0 && !bUtilities && W != None && InputOwner.Inventory.Registry.IsOwned(W) && W.UsesAmmo())
        {
            if (Pair != None && Pair.Members[0] != None && Pair.Members[1] != None)
                DetailLabel = string(Pair.Members[0].AmmoCount[0] + Pair.Members[1].AmmoCount[0]) $ " / " $ Pair.SharedReserve();
            else DetailLabel = LoadedLabel(W) $ " / " $ W.GetSpareAmmoForHUD();
        }
    }
    if ((OldHand != HoverHand || OldRow != HoverRow) && HoverHand >= 0)
    {
        InputOwner.Grenade.Pulse(Hand, 0.08, 0.018);
        HoverTime = WorldInfo.RealTimeSeconds;
    }
    NewKey = string(MenuPage) @ Page @ bUtilities @ HoverHand @ HoverRow @ WeaponLabel @ DetailLabel
        @ (class'VRWorldWeaponPolicy'.static.Enabled() && InputOwner.Bridge.bWorldWeaponDrops) @ InputOwner.Bridge.bAllowOtherWeaponPickup
        @ ((HoverHand >= 0 && MenuPage == 0) ? string(int(Atan2(CursorX, CursorY) * 60 / Pi)) : "")
        @ Choices.Length @ InputOwner.SelectionMessage[Hand]
        @ InputOwner.Inventory.Registry.HandRevision[0] @ InputOwner.Inventory.Registry.HandRevision[1];
    // Other-hand swaps and equal-size inventory replacements also change the
    // icons/HELD markers even while this thumb rests on the same selection.
    // Ammunition too, so a bar redraws while the wheel stays open.
    for (I = 0; I < Choices.Length; ++I)
    {
        NewKey @= string(Choices[I].Item) $ ":" $ Choices[I].Item.GetTotalAmmoAmount(0)
            @ string(Choices[I].CombinedPair) @ string(Choices[I].SecondItem);
        if (Choices[I].CombinedPair != None)
            NewKey @= Choices[I].CombinedPair.Revision @ Choices[I].CombinedPair.TotalRounds()
                @ Choices[I].Item.AmmoCount[0] @ Choices[I].SecondItem.AmmoCount[0];
    }
    // Async content/mip completion can arrive after the opening burst ends,
    // without changing ammo or selection. Track the exact rendered row actor
    // (including a resolved pair member), not just the inventory choice.
    if (MenuPage == 0 && !bUtilities)
        for (Row = 1; Row <= WeaponRows(); ++Row)
        {
            W = RowItem(Row);
            NewKey @= string(W) @ LocationLabel(W);
            if (W == None) continue;
            Icon = RowIcon(Row, W);
            NewKey @= W.WeaponContentLoaded @ string(Icon);
            if (Icon != None) NewKey @= Icon.SizeX @ Icon.SizeY @ Icon.ResidentMips;
        }
    if (ContentKey != NewKey) { ContentKey = NewKey; Display.bNeedsUpdate = true; }
}

// True closes the wheel. Page/utility changes consume a click but stay open.
function bool CommitSelection()
{
    local KFWeapon W;
    local VRWeaponPair Pair;
    local int Index;
    if (HoverHand < 0 || HoverRow < 0) return true;
    if (MenuPage != 0) return InputOwner.Bridge.CalibrationPanel.Activate(self, HoverHand, HoverRow);
    if (bUtilities)
    {
        if (HoverRow == 0) return InputOwner.DropHeldWeapon(Hand);
        // Stays open so repeated clicks toss more, like tapping stock B.
        if (HoverRow == 1) { InputOwner.TossDosh(Hand); return false; }
        if (HoverRow == 2 && (class'VRWorldWeaponPolicy'.static.Enabled() && InputOwner.Bridge.bWorldWeaponDrops))
        {
            InputOwner.Bridge.bAllowOtherWeaponPickup = !InputOwner.Bridge.bAllowOtherWeaponPickup;
            InputOwner.Bridge.SavePreferences();
            InputOwner.ModeFeedback(Hand, true);
            ContentKey = "";
            return false;
        }
        if (HoverRow == ((class'VRWorldWeaponPolicy'.static.Enabled() && InputOwner.Bridge.bWorldWeaponDrops) ? 3 : 2))
        { class'VRPlayerAudio'.static.ToggleMute(InputOwner.Bridge.PC); ContentKey = ""; return false; }
        bUtilities = false;
        return false;
    }
    if (HoverRow == UtilitiesRow) { bUtilities = true; HoverRow = -1; return false; }
    if (HoverRow == PreviousPageRow || HoverRow == NextPageRow)
    {
        Page = (Page + PageCount() + (HoverRow == NextPageRow ? 1 : -1)) % PageCount();
        HoverHand = -1; HoverRow = -1;
        InputOwner.Inventory.Pulse(Hand);
        return false;
    }
    W = RowItem(HoverRow);
    Pair = RowPair(HoverRow);
    if (Pair != None)
    {
        if (!InputOwner.Bridge.bToggleGrip && (InputOwner.Bridge.NativeGripMask & 3) != 3)
        {
            InputOwner.SelectionMessage[Hand] = "HOLD BOTH GRIPS TO DRAW PAIR";
            InputOwner.ModeFeedback(Hand, false);
            return false;
        }
        if (InputOwner.IsSelectorOpen(1 - HoverHand))
        {
            InputOwner.SelectionMessage[Hand] = "CLOSE OTHER WEAPON WHEEL";
            InputOwner.ModeFeedback(Hand, false);
            return false;
        }
        Index = ChoiceForRow(HoverRow);
        if (Index < 0 || W == None || !InputOwner.Inventory.DrawExistingPair(Pair, HoverHand,
            Choices[Index].Item, Choices[Index].SecondItem))
        {
            InputOwner.SelectionMessage[Hand] = "PAIR NEEDS BOTH HANDS FREE AND READY";
            InputOwner.ModeFeedback(Hand, false);
            return false;
        }
        InputOwner.SelectionMessage[Hand] = "";
        InputOwner.RefreshWeapon(0); InputOwner.RefreshWeapon(1);
        InputOwner.Inventory.PlaceAll();
        InputOwner.ModeFeedback(Hand, true);
        return true;
    }
    if (HoverRow != 0 && !Available(W, HoverHand))
    {
        if (W == None) return true;
        InputOwner.SelectionMessage[Hand] = "OTHER HAND HOLDS IT";
        InputOwner.ModeFeedback(Hand, false);
        return false;
    }
    if (W != None && !InputOwner.Inventory.CanDraw(W)
        && class'VRWeaponPair'.static.MemberClassFor(KFWeap_DualBase(W)) == None)
    {
        InputOwner.SelectionMessage[Hand] = "ITEM NOT READY";
        InputOwner.ModeFeedback(Hand, false);
        return false;
    }
    Index = ChoiceForRow(HoverRow);
    if (InputOwner.Inventory.Draw(HoverHand, W,
        W != None && KFWeap_DualBase(W) != None && Index >= 0,
        Index >= 0 ? Choices[Index].StockMember : 0))
    {
        InputOwner.SelectionMessage[Hand] = "";
        InputOwner.Bridge.Hands[HoverHand].bTriggerArmed = false;
        InputOwner.InputState[HoverHand].bUpperArmed = false;
        InputOwner.RefreshWeapon(HoverHand);
        InputOwner.Inventory.PlaceAll();
        InputOwner.ModeFeedback(Hand, true);
    }
    else
    {
        InputOwner.SelectionMessage[Hand] = "DRAW REFUSED";
        InputOwner.ModeFeedback(Hand, false);
        return false;
    }
    return true;
}

simulated function bool Collapsing()
{
    return CollapseStart > 0 && WorldInfo.RealTimeSeconds - CollapseStart < CollapseSeconds;
}

// Called when a click closes the wheel: it falls back into the hand that chose.
simulated function BeginCollapse()
{
    CollapseStart = WorldInfo.RealTimeSeconds;
}

// Ease out with a slight overshoot past 1.
simulated function float BackOut(float T)
{
    return 1 + 2.70158 * (T - 1) * (T - 1) * (T - 1) + 1.70158 * Square(T - 1);
}

simulated function PlaceSelector()
{
    local vector Position, Scale3D;
    local rotator Facing;
    local float Now, Grow, Travel, Size, Opacity;
    if (InputOwner == None || !InputOwner.ContextValid() || (!InputOwner.IsSelectorOpen(Hand) && !Collapsing()))
    { HideSelector(); return; }
    Now = WorldInfo.RealTimeSeconds;
    Position = InputOwner.Bridge.Human.Location + AnchorOffset;
    Facing = AnchorRotation;
    if (CollapseStart > 0)
    {
        Travel = Square(FClamp((Now - CollapseStart) / CollapseSeconds, 0, 1));
        Position = VLerp(Position, InputOwner.Bridge.Hands[(CollapseHand == 0 || CollapseHand == 1) ? CollapseHand : Hand].Position, Travel);
        Size = Lerp(1.0, 0.1, Travel);
        Opacity = 1 - Travel;
    }
    else
    {
        // Bursts out of the opening hand, overshoots and settles at the anchor.
        Grow = FClamp((Now - OpenTime) / OpenSeconds, 0, 1);
        Travel = 1 - (1 - Grow) ** 3;
        Position = VLerp(InputOwner.Bridge.Hands[Hand].Position, Position, Travel);
        Facing.Roll -= int(OpenSpin * (1 - Travel));
        Size = Lerp(0.12, 1.0, BackOut(Grow));
        Opacity = FMin(1, Grow * 3);
    }
    if (MenuPage != 0) InputOwner.Bridge.CalibrationPanel.Preview(self);
    Surface.SetTranslation(Position);
    Surface.SetRotation(Facing);
    Scale3D.X = 0.00009765625;
    Scale3D.Y = (UsesGrid() ? 0.28125 * InputOwner.Bridge.WeaponMenuSize() : (MenuPage == 0 ? 0.28125 : 0.21875)) * Size;
    Scale3D.Z = Scale3D.Y;
    Surface.SetScale3D(Scale3D);
    if (Abs(Opacity - LastOpacity) > 0.01 || (Opacity >= 1 && LastOpacity < 1))
    {
        LastOpacity = Opacity;
        DisplayMaterial.SetScalarParameterValue('Scalar_Opacity', Opacity);
    }
    // The burst and the hover pop are drawn into the texture: redraw while
    // they run and once more when they end.
    if (MenuPage == 0 && CollapseStart <= 0 && (Now - OpenTime < BurstSeconds || Now - HoverTime < PopSeconds))
    { bAnimating = true; Display.bNeedsUpdate = true; }
    else if (bAnimating) { bAnimating = false; Display.bNeedsUpdate = true; }
    bPresented = bDrawn;
    Surface.SetHidden(!bPresented);
    Surface.ForceUpdate(true);
    PlaceBeam(0, RayBeamLeft);
    PlaceBeam(1, RayBeamRight);
    LastPlacement = Now;
}

simulated function HideSelector()
{
    Surface.SetHidden(true);
    if (RayBeamLeft != None) RayBeamLeft.SetHidden(true);
    if (RayBeamRight != None) RayBeamRight.SetHidden(true);
    bPresented = false;
}

simulated function float LinearChannel(byte Value)
{
    local float S;
    S = float(Value) / 255.0;
    return S <= 0.04045 ? S / 12.92 : ((S + 0.055) / 1.055) ** 2.4;
}

simulated function Box(Canvas C, float X, float Y, float Width, float Height, color Tint)
{
    C.SetPos(X * PixelScale, Y * PixelScale);
    C.DrawColor = Tint;
    C.DrawTile(C.DefaultTexture, Width * PixelScale, Height * PixelScale, 0, 0, C.DefaultTexture.SizeX, C.DefaultTexture.SizeY,
        MakeLinearColor(LinearChannel(Tint.R), LinearChannel(Tint.G), LinearChannel(Tint.B), float(Tint.A) / 255.0),
        false, BLEND_Opaque);
}

simulated function Text(Canvas C, string Value, float X, float Y, float Width, float Height, color Tint, optional bool Centered,
    optional bool RightAligned)
{
    local float XL, YL, Scale;
    local string ShortValue;
    if (Value == "") return;
    C.Font = class'KFGameEngine'.static.GetKFCanvasFont();
    if (C.Font == None) C.Font = class'Engine'.static.GetLargeFont();
    C.TextSize(Value, XL, YL);
    Scale = Height / FMax(1, YL);
    ShortValue = Value;
    while (XL * Scale > Width && Len(ShortValue) > 1)
    {
        ShortValue = Left(ShortValue, Len(ShortValue) - 1);
        Value = ShortValue $ "...";
        C.TextSize(Value, XL, YL);
    }
    if (Centered) X += (Width - XL * Scale) * 0.5;
    else if (RightAligned) X += Width - XL * Scale;
    // One pass only. The native HudTextAlpha fix writes glyph coverage into
    // these transparent targets, so an offset dark pass became a second,
    // near-opaque copy of every label 4 px down-right: doubled text.
    C.SetPos(X * PixelScale, Y * PixelScale);
    C.DrawColor = Tint;
    C.DrawText(Value, false, Scale * PixelScale, Scale * PixelScale);
}

// A line in layout units, about one layout unit thick at any PixelScale.
simulated function Line(Canvas C, float X1, float Y1, float X2, float Y2, color Tint)
{
    local int I, N;
    N = Max(1, int(PixelScale + 0.5));
    for (I = 0; I < N; ++I)
        C.Draw2DLine(X1 * PixelScale + I, Y1 * PixelScale, X2 * PixelScale + I, Y2 * PixelScale, Tint);
}

simulated function string ColumnSubtitle(int H, int Row)
{
    if (MenuPage == 0)
    {
        if (H == HoverHand) return H == 0 ? "EQUIP LEFT" : "EQUIP RIGHT";
        return H == 0 ? "LEFT HAND" : "RIGHT HAND";
    }
    if (InputOwner != None && InputOwner.Bridge != None && InputOwner.Bridge.CalibrationPanel != None)
        return InputOwner.Bridge.CalibrationPanel.Subtitle(self, H, Row);
    return H == 0 ? "LEFT" : "RIGHT";
}

simulated function RenderDisplay(Canvas C)
{
    local int H, Row;
    local float X, Y;
    local KFWeapon W;
    local bool bUnavailable;
    if (InputOwner == None || C == None) return;
    PixelScale = DisplaySize / 768.0;
    Box(C, 0, 0, 768, 768, MakeColor(0,0,0,0));
    if (MenuPage == 0)
    {
        if (UsesGrid()) RenderGrid(C);
        else RenderRadial(C);
        bDrawn = true;
        return;
    }
    for (H = 0; H < 2; ++H)
        for (Row = 0; Row < 6; ++Row)
        {
            if (RowLabel(H, Row) == "") continue;
            X = H == 0 ? 4 : 440; Y = 54 + Row * 110;
            W = RowItem(Row);
            bUnavailable = MenuPage == 0 && !bUtilities && W != None
                && InputOwner.Inventory.Registry.IsOwned(W) && !Available(W, H);
            Box(C, X, Y + 2, 324, 104, bUnavailable ? MakeColor(55,28,28,200)
                : ((H == HoverHand && Row == HoverRow) ? Red : Backing));
            Text(C, ColumnSubtitle(H, Row), X + 12, Y + 10, 300, 20, Muted);
            Text(C, RowLabel(H, Row), X + 12, Y + 48, 300, 30,
                bUnavailable ? MakeColor(190,123,123,255) : Ink);
            if (MenuPage == 0 && !bUtilities && W != None && InputOwner.Inventory.Registry.IsOwned(W) && W.UsesAmmo())
                Text(C, LoadedLabel(W) $ "/" $ W.MagazineCapacity[0] @ "RESERVE" @ W.GetSpareAmmoForHUD(),
                    X + 12, Y + 82, 300, 16, Muted);
        }
    if (InputOwner.SelectionMessage[Hand] != "")
    {
        Text(C, InputOwner.SelectionMessage[Hand], 40, 730, 688, 26, Red);
    }
    bDrawn = true;
}

// Fallback when the spray masks are missing: fine segmented arcs.
simulated function Arc(Canvas C, float Radius, float Begin, float End, color Tint, optional int Thickness)
{
    local int I, T;
    local float A, B, R;
    for (T = 0; T < Max(1, Thickness); ++T)
    {
        R = Radius + T;
        for (I = 0; I < 16; ++I)
        {
            A = Begin + (End - Begin) * I / 16;
            B = Begin + (End - Begin) * (I + 1) / 16;
            Line(C, 384 + Sin(A)*R, 364 - Cos(A)*R, 384 + Sin(B)*R, 364 - Cos(B)*R, Tint);
        }
    }
}

simulated function OpenHandIcon(Canvas C, float X, float Y, color Tint)
{
    Box(C, X - 22, Y - 5, 44, 38, Tint);
    Box(C, X - 22, Y - 35, 8, 34, Tint);
    Box(C, X - 10, Y - 47, 8, 46, Tint);
    Box(C, X + 2, Y - 43, 8, 42, Tint);
    Box(C, X + 14, Y - 31, 8, 30, Tint);
    Box(C, X - 36, Y + 2, 12, 25, Tint);
}

// One spray mask from the atlas, tinted. White RGB with the shape in alpha.
simulated function SprayTile(Canvas C, float X, float Y, float Width, float Height,
    float U, float V, float UL, float VL, color Tint)
{
    if (SprayTexture == None) return;
    C.SetPos(X * PixelScale, Y * PixelScale);
    C.DrawTile(SprayTexture, Width * PixelScale, Height * PixelScale, U, V, UL, VL,
        MakeLinearColor(LinearChannel(Tint.R), LinearChannel(Tint.G), LinearChannel(Tint.B), float(Tint.A) / 255.0),
        false, BLEND_Translucent);
}

// The red brush slash behind the highlighted item.
simulated function bool SpraySlash(Canvas C, float X, float Y, float Scale)
{
    if (SprayTexture == None) return false;
    C.SetPos((X - 135 * Scale) * PixelScale, (Y - 51 * Scale) * PixelScale);
    C.DrawColor = SlashRed;
    C.DrawRotatedTile(SprayTexture, SlashRotation, 270 * Scale * PixelScale, 102 * Scale * PixelScale, 0, 0, 512, 192);
    return true;
}

// Share of a weapon's ammunition left: magazine plus reserve over the most it
// can carry (stock GetTotalAmmoAmount / GetMaxAmmoAmount). The syringe shows
// its heal charge. -1 when there is nothing to show (melee, open hand).
simulated function float AmmoShare(KFWeapon W, out color Fill, optional VRWeaponPair Pair)
{
    local float Max, Share;
    if (W == None) return -1;
    if (Pair != None && Pair.PairState == 2 && Pair.Members[0] != None && Pair.Members[1] != None)
    {
        Max = Pair.Members[0].MagazineCapacity[0] + Pair.Members[1].MagazineCapacity[0] + Pair.SourceReserveCapacity;
        if (Max <= 0) return -1;
        Share = FClamp(float(Pair.TotalRounds()) / Max, 0, 1);
        Fill = Share < 0.25 ? AmmoLow : Ink;
        return Share;
    }
    if (KFWeap_HealerBase(W) != None)
    {
        Fill = HealCharge;
        if (W.MagazineCapacity[0] <= 0) return -1;
        return FClamp(float(W.AmmoCount[0]) / W.MagazineCapacity[0], 0, 1);
    }
    Max = W.GetMaxAmmoAmount(0);
    if (!W.UsesAmmo() || Max <= 0) return -1;
    Share = FClamp(W.GetTotalAmmoAmount(0) / Max, 0, 1);
    Fill = Share < 0.25 ? AmmoLow : Ink;
    return Share;
}

simulated function AmmoBar(Canvas C, float X, float Y, KFWeapon W, bool Selected, optional VRWeaponPair Pair)
{
    local float Share, Max, ReloadSize;
    local color Fill;
    Share = AmmoShare(W, Fill, Pair);
    if (Share < 0) return;
    if (Selected && Share >= 0.25 && KFWeap_HealerBase(W) == None) Fill = MakeColor(255,255,255,255);
    if (Share <= 0)
    {
        SprayTile(C, X - 50, Y - 7, 100, 14, 0, 192, 512, 48, SlashRed);
        SprayTile(C, X - 47, Y - 4, 94, 8, 0, 192, 512, 48, MakeColor(18,3,3,255));
        if (SprayTexture == None) Box(C, X - 50, Y - 2, 100, 4, Red);
        Text(C, "EMPTY", X - 40, Y + 9, 80, 15, Red, true);
        return;
    }
    if (SprayTexture == None)
    {
        Box(C, X - 50, Y - 3, 100, 6, MakeColor(0,0,0,140));
        Box(C, X - 50, Y - 3, 100 * Share, 6, Fill);
    }
    SprayTile(C, X - 50, Y - 6, 100, 12, 0, 192, 512, 48, MakeColor(0,0,0,140));
    SprayTile(C, X - 50, Y - 5, FMax(10, 100 * Share), 10, 0, 192, 512, 48, Fill);
    // One magazine's worth, so "less than one reload left" reads at a glance.
    Max = W.GetMaxAmmoAmount(0);
    ReloadSize = W.MagazineCapacity[0];
    if (Pair != None)
    {
        ReloadSize += Pair.Members[1].MagazineCapacity[0];
        Max = ReloadSize + Pair.SourceReserveCapacity;
    }
    if (KFWeap_HealerBase(W) == None && ReloadSize < Max)
        Box(C, X - 51 + 100 * ReloadSize / Max, Y - 7, 2, 14, Selected ? SlashRed : Ink);
}

simulated function RenderRadial(Canvas C)
{
    local int Slot, Row, Count;
    local float Angle, Edge, Sector, X, Y, Width, Height, IconWidth, Now, Burst, Pop, Size;
    local KFWeapon W;
    local VRWeaponPair Pair;
    local Texture2D Icon;
    local color Tint, Fill;
    local bool Selected, Usable, DiagnoseIcons;
    local string ItemLocation;
    Now = WorldInfo.RealTimeSeconds;
    Count = RadialCount(); Sector = 2 * Pi / Count;
    // One initial and one settled sample per selector lifetime. This identifies
    // the actors/textures behind GPU draws without logging every frame.
    DiagnoseIcons = IconDiagnosticFrames == 0 || (IconDiagnosticFrames == 1 && Now - OpenTime >= BurstSeconds);
    if (DiagnoseIcons) ++IconDiagnosticFrames;
    // Neighbouring silhouettes stay apart at ten sectors (158 px apart).
    IconWidth = FMin(156, 2 * WheelRadius * Sin(Sector * 0.5) * 0.8);
    // Smoke behind the whole wheel keeps the stencil legible over bright levels.
    SprayTile(C, 0, 0, 768, 768, 0, 256, 256, 256, MakeColor(0,0,0,255));
    // A spray ring flung outward while the wheel opens.
    Burst = (Now - OpenTime) / BurstSeconds;
    if (Burst >= 0 && Burst < 1)
    {
        Size = 300 + 460 * (1 - Square(1 - Burst));
        SprayTile(C, 384 - Size * 0.5, 364 - Size * 0.5, Size, Size, 256, 256, 256, 256,
            MakeColor(SlashRed.R, SlashRed.G, SlashRed.B, int(215 * (1 - Burst))));
    }
    Pop = FClamp((Now - HoverTime) / PopSeconds, 0, 1);
    for (Slot = 0; Slot < Count; ++Slot)
    {
        Row = SectorRow(Slot); Selected = Row == HoverRow;
        Angle = Sector * Slot;
        X = 384 + Sin(Angle) * WheelRadius; Y = 364 - Cos(Angle) * WheelRadius;
        if (SprayTexture != None)
        {
            Edge = Angle + Sector * 0.5;
            Line(C, 384 + Sin(Edge) * 196, 364 - Cos(Edge) * 196, 384 + Sin(Edge) * 232, 364 - Cos(Edge) * 232,
                MakeColor(96,94,89,255));
        }
        else Arc(C, 323, Angle - Sector * 0.41, Angle + Sector * 0.41,
            Selected ? Red : MakeColor(143,146,145,100), Selected ? 6 : 1);
        if (!RowSelectable(Row)) continue;
        W = bUtilities ? None : RowItem(Row);
        Pair = RowPair(Row);
        Usable = Pair != None ? (InputOwner.Inventory.PairHandsFree(Pair) && !InputOwner.IsSelectorOpen(1 - Hand))
            : (W == None || Available(W, Hand));
        Tint = Usable ? Ink : Muted;
        // An empty gun stays selectable but fades back.
        if (AmmoShare(W, Fill, Pair) == 0) Tint = MakeColor(Tint.R, Tint.G, Tint.B, 90);
        if (Selected)
        {
            Tint = Usable ? MakeColor(255,255,255,255) : Red;
            if (!SpraySlash(C, X, Y, 0.6 + 0.4 * BackOut(Pop)))
                Arc(C, 180, Angle - Sector * 0.33, Angle + Sector * 0.33, Red, 3);
        }
        Icon = RowIcon(Row, W);
        if (DiagnoseIcons && W != None)
        {
            `log("KF2VR_SELECTOR_ICON hand=" $ Hand @ "sample=" $ IconDiagnosticFrames
                @ "row=" $ Row @ "weapon=" $ W @ "content=" $ W.WeaponContentLoaded @ "texture=" $ Icon);
            if (Icon != None)
                `log("KF2VR_SELECTOR_TEXTURE hand=" $ Hand @ "row=" $ Row @ "size=" $ Icon.SizeX $ "x" $ Icon.SizeY
                    @ "resident=" $ Icon.ResidentMips);
        }
        if (Icon != None && Icon.SizeX > 0 && Icon.SizeY > 0)
        {
            Width = Selected ? IconWidth * 1.16 * (1 + 0.12 * Sin(Pi * Pop)) : IconWidth;
            Height = Width * float(Icon.SizeY) / FMax(1, Icon.SizeX);
            if (Height > 98) { Width *= 98 / Height; Height = 98; }
            C.SetPos((X - Width*0.5) * PixelScale, (Y - Height*0.5) * PixelScale); C.DrawColor = Tint;
            // Match world HUD art: keep the silhouette's alpha and tint explicit
            // when drawing into this transparent ScriptedTexture.
            C.DrawTile(Icon, Width * PixelScale, Height * PixelScale, 0, 0, Icon.SizeX, Icon.SizeY,
                MakeLinearColor(LinearChannel(Tint.R), LinearChannel(Tint.G), LinearChannel(Tint.B), float(Tint.A) / 255.0),
                false, BLEND_Translucent);
            AmmoBar(C, X, Y + 44, W, Selected, Pair);
            if (Pair != None) Text(C, "PAIR", X - 38, Y + 58, 76, 17, Muted, true);
            ItemLocation = LocationLabel(W);
            if (Pair == None && ItemLocation != "") Text(C, ItemLocation, X - 48, Y + 58, 96, 17, Muted, true);
            if (InputOwner.Inventory.Registry.GetPrimary(Hand) != None
                && InputOwner.Inventory.Registry.GetPrimary(Hand).Item == W)
                Box(C, X - 13, Y + 78, 26, 4, Red);
        }
        else if (!bUtilities && Row == 0) OpenHandIcon(C, X, Y, Tint);
        else if (Row == UtilitiesRow) Text(C, "TOOLS", X - 48, Y - 16, 96, 32, Tint, true);
        else if (Row == NextPageRow)
        {
            Text(C, ">>", X - 32, Y - 30, 76, 44, Tint);
            Text(C, "PAGE" @ (Page + 1) $ "/" $ PageCount(), X - 50, Y + 16, 100, 18, Selected ? Tint : Muted, true);
        }
        else if (bUtilities && Row == 2 && (class'VRWorldWeaponPolicy'.static.Enabled() && InputOwner.Bridge.bWorldWeaponDrops))
        {
            Text(C, "SHARE GEAR", X - 90, Y - 24, 180, 16, Tint, true);
            Text(C, "PICKUP: " $ (InputOwner.Bridge.bAllowOtherWeaponPickup ? "ON" : "OFF"), X - 90, Y + 2, 180, 20, Tint, true);
        }
        else Text(C, RowLabel(Hand, Row), X - 70, Y - 15, 140, 28, Tint);
    }
    // Pointing pip: the exact cursor direction inside the highlighted wedge.
    if (HoverRow >= 0)
    {
        Angle = Atan2(CursorX, CursorY);
        Box(C, 384 + Sin(Angle) * 165 - 6, 364 - Cos(Angle) * 165 - 6, 12, 12, Red);
    }
    Text(C, Hand == 0 ? "LEFT HAND" : "RIGHT HAND", 284, 280, 200, 16, HandInk, true);
    if (bUtilities && HoverRow == 2 && (class'VRWorldWeaponPolicy'.static.Enabled() && InputOwner.Bridge.bWorldWeaponDrops))
    {
        Text(C, "SHARE GEAR", 216, 300, 336, 18, Ink, true);
        Text(C, "TO PICK UP: " $ (InputOwner.Bridge.bAllowOtherWeaponPickup ? "ON" : "OFF"), 216, 321, 336, 18, Ink, true);
    }
    else Text(C, WeaponLabel, 216, 302, 336, 36, Ink, true);
    if (WeaponLabel != "") SprayTile(C, 284, 342, 200, 10, 0, 192, 512, 48, SlashRed);
    W = (HoverRow >= 0 && !bUtilities) ? RowItem(HoverRow) : None;
    Pair = RowPair(HoverRow);
    if (W != None && InputOwner.Inventory.Registry.IsOwned(W) && W.UsesAmmo())
    {
        if (Pair != None && Pair.Members[0] != None && Pair.Members[1] != None)
        {
            Text(C, string(Pair.Members[0].AmmoCount[0] + Pair.Members[1].AmmoCount[0]),
                180, 358, 200, 60, MakeColor(255,255,255,255), false, true);
            Text(C, "/" $ Pair.SharedReserve(), 388, 384, 180, 30, Muted);
        }
        else
        {
            Text(C, LoadedLabel(W), 180, 358, 200, 60, MakeColor(255,255,255,255), false, true);
            Text(C, "/" $ W.GetSpareAmmoForHUD(), 388, 384, 180, 30, Muted);
        }
    }
    Text(C, ConfirmationHint(), 254, 436, 260, 16, Muted, true);
    if (PageCount() > 1 && !bUtilities)
        Text(C, string(Page + 1) $ " / " $ PageCount(), 352, 711, 96, 20, Muted);
    Text(C, InputOwner.SelectionMessage[Hand], 144, 745, 480, 20, Red);
}

// ---------------------------------------------------------------------------
// Square grid
// ---------------------------------------------------------------------------

simulated function bool UsesGrid()
{
    return InputOwner != None && InputOwner.GridMode() && MenuPage == 0;
}

// A ray is live on this panel for its own hand, and for the other hand while
// both share this panel. A closed hand never points.
simulated function bool RayHand(int H)
{
    if (InputOwner == None || H < 0 || H > 1 || !InputOwner.IsSelectorOpen(H) || InputOwner.GridPicked(H)) return false;
    if (H == Hand) return true;
    return InputOwner.SharedGrid() && InputOwner.GridHost == Hand;
}

simulated function ResetRay(int H)
{
    if (H < 0 || H > 1) return;
    GridHover[H] = -1; GridHalf[H] = 0; GridOnPanel[H] = 0; GridRayTime[H] = 0;
    ContentKey = "";
}

// The controller's own pointing direction, as the wheel cursor read it; the
// firearm aim correction is left out.
simulated function vector RayDirection(int H)
{
    return vector(H == 0 ? InputOwner.Bridge.LeftRotation : InputOwner.Bridge.RightRotation);
}

// Settled panel width in UU (the engine cube is 256 UU; see PlaceSelector).
simulated function float GridPanelSize()
{
    return 256.0 * 0.28125 * InputOwner.Bridge.WeaponMenuSize();
}

// Intersects hand H's ray with the settled panel plane (the open burst and the
// collapse only animate the drawing). PX/PY are texture pixels and may lie
// outside the panel; false when the ray is near parallel to the plane, points
// away from it, or starts beyond it.
simulated function bool RayPlaneHit(int H, out vector Hit, out float PX, out float PY)
{
    local vector Origin, Direction, Center;
    local float Facing, Distance, Scale;
    if (InputOwner == None || InputOwner.Bridge == None || InputOwner.Bridge.Human == None) return false;
    Origin = InputOwner.Bridge.Hands[H].Position;
    Direction = RayDirection(H);
    Center = InputOwner.Bridge.Human.Location + AnchorOffset;
    Facing = Direction dot AxisForward;
    // Within about 80 degrees of the panel normal; flatter rays skate along it.
    if (Facing < 0.17) return false;
    Distance = ((Center - Origin) dot AxisForward) / Facing;
    if (Distance <= 0 || Distance > 1000) return false;
    Hit = Origin + Direction * Distance;
    Scale = 768.0 / GridPanelSize();
    PX = 384 + ((Hit - Center) dot AxisRight) * Scale;
    PY = 384 - ((Hit - Center) dot AxisUp) * Scale;
    return true;
}

simulated function float SlotLeft(int Slot) { return GridLeft + (Slot % GridColumns) * CellSize; }
simulated function float SlotTop(int Slot) { return GridTop + (Slot / GridColumns) * CellSize; }
simulated function bool GridPaged() { return Cells.Length > GridColumns * GridRows; }
simulated function int CellsPerPage() { return GridPaged() ? GridColumns * GridRows - 1 : GridColumns * GridRows; }
simulated function int GridPageCount() { return Max(1, (Cells.Length + CellsPerPage() - 1) / CellsPerPage()); }

// Cell index shown in a slot of the current page, NextSlot for the paging
// square (the last slot of every page of a long inventory), -1 when empty.
simulated function int SlotCell(int Slot)
{
    local int Index;
    if (Slot < 0 || Slot >= GridColumns * GridRows) return -1;
    if (GridPaged() && Slot == GridColumns * GridRows - 1) return NextSlot;
    Index = GridPage * CellsPerPage() + Slot;
    return Index < Cells.Length ? Index : -1;
}

// Weapons first in wheel order (two identical pistols share one split
// square), then EMPTY HAND, the wheel's tools, and the calibration pages the
// VR menu otherwise opens on the hands.
function BuildCells()
{
    local GridCell Cell;
    local array<int> Used;
    local int I, J;
    local KFWeapon W;
    local VRWeaponPair Pair;
    local VRCalibrationPanel Panel;
    Cells.Length = 0;
    Used.Length = Choices.Length;
    for (I = 0; I < Choices.Length; ++I)
    {
        if (Used[I] != 0) continue;
        Used[I] = 1;
        Cell.Kind = GridWeapon; Cell.Choice = I; Cell.Partner = -1; Cell.Pair = None;
        W = Choices[I].Item;
        Pair = class'VRWeaponPair'.static.ForMember(W);
        if (Pair != None && (Pair.PairState != 2 || Pair.Members[0] == None || Pair.Members[1] == None)) Pair = None;
        for (J = I + 1; J < Choices.Length && Cell.Partner < 0; ++J)
        {
            if (Used[J] != 0) continue;
            if (Pair != None)
            {
                if ((Pair.Members[0] == W && Choices[J].Item == Pair.Members[1])
                    || (Pair.Members[1] == W && Choices[J].Item == Pair.Members[0])) Cell.Partner = J;
            }
            else if (Choices[J].Item == W && Choices[J].StockMember != Choices[I].StockMember) Cell.Partner = J;
        }
        if (Cell.Partner >= 0) { Used[Cell.Partner] = 1; Cell.Pair = Pair; }
        Cells.AddItem(Cell);
    }
    Cell.Partner = -1; Cell.Pair = None;
    Cell.Kind = GridOpenHand; Cell.Choice = 0; Cells.AddItem(Cell);
    Cell.Kind = GridTool;
    Cell.Choice = ToolDrop; Cells.AddItem(Cell);
    Cell.Choice = ToolDosh; Cells.AddItem(Cell);
    if (class'VRWorldWeaponPolicy'.static.Enabled() && InputOwner.Bridge.bWorldWeaponDrops)
    { Cell.Choice = ToolShare; Cells.AddItem(Cell); }
    Cell.Choice = ToolMic; Cells.AddItem(Cell);
    Panel = InputOwner.Bridge.CalibrationPanel;
    if (Panel == None) return;
    Cell.Kind = GridSettings;
    Cell.Choice = 1; Cells.AddItem(Cell);
    Cell.Choice = 2; Cells.AddItem(Cell);
    Cell.Choice = 3; Cells.AddItem(Cell);
    // Practice and its armory only while a practice range is running; the
    // VR menu starts practice, since that pauses waves and enables cheats.
    if (Panel.Practice() != None || InputOwner.Bridge.NetworkPracticeActive())
    {
        Cell.Choice = 4; Cells.AddItem(Cell);
        Cell.Choice = 5; Cells.AddItem(Cell);
    }
    if (Panel.SandboxActive()) { Cell.Choice = 10; Cells.AddItem(Cell); }
}

simulated function string SettingsTitle(int CalibrationPage)
{
    switch (CalibrationPage)
    {
    case 1: return "GUN FIT";
    case 2: return "PLAYER FIT";
    case 3: return "MENU POSITION";
    case 4: return "PRACTICE";
    case 5: return "ARMORY";
    case 10: return "SANDBOX";
    }
    return "SETTINGS";
}

// The exact owned actor behind a choice, or None once it is gone.
simulated function KFWeapon GridItem(int ChoiceAt)
{
    local KFWeapon W;
    if (ChoiceAt < 0 || ChoiceAt >= Choices.Length) return None;
    W = Choices[ChoiceAt].Item;
    return (W != None && !W.bDeleteMe && Selectable(W)) ? W : None;
}

simulated function int HeldHand(KFWeapon W)
{
    local VRWeaponRuntime R;
    if (W == None) return -1;
    R = InputOwner.Inventory.Registry.FindItem(W);
    if (R == None) return -1;
    if (R.PrimaryHand >= 0) return R.PrimaryHand;
    return R.SupportHand;
}

simulated function string HeldMark(KFWeapon W)
{
    local int H;
    H = HeldHand(W);
    if (H == 0) return "L";
    if (H == 1) return "R";
    return "";
}

// One pistol of a split square for hand H: the one it already holds, else
// one the other hand does not hold.
simulated function int SingleChoice(GridCell Cell, int H)
{
    local KFWeapon A, B;
    if (Cell.Partner < 0) return Cell.Choice;
    A = Choices[Cell.Choice].Item; B = Choices[Cell.Partner].Item;
    if (HeldHand(A) == H) return Cell.Choice;
    if (HeldHand(B) == H) return Cell.Partner;
    if (HeldHand(A) < 0) return Cell.Choice;
    if (HeldHand(B) < 0) return Cell.Partner;
    return Cell.Choice;
}

simulated function string WeaponName(KFWeapon W, bool bSingle)
{
    local VRWeaponPair Pair;
    local KFWeap_DualBase Dual;
    if (W == None) return "--";
    Pair = class'VRWeaponPair'.static.ForMember(W);
    if (Pair != None && Pair.StockItem != None && Pair.StockItem.SingleClass != None)
        return Pair.StockItem.SingleClass.default.ItemName;
    Dual = KFWeap_DualBase(W);
    if (bSingle && Dual != None && Dual.SingleClass != None) return Dual.SingleClass.default.ItemName;
    return W.GetHumanReadableName();
}

simulated function Texture2D WeaponIcon(KFWeapon W)
{
    local KFWeap_DualBase Dual;
    if (W == None) return None;
    Dual = KFWeap_DualBase(W);
    if (Dual != None && Dual.SingleClass != None) return Dual.SingleClass.default.WeaponSelectTexture;
    return W.WeaponSelectTexture;
}

simulated function string AmmoLine(KFWeapon W)
{
    local color Fill;
    if (W == None || !InputOwner.Inventory.Registry.IsOwned(W)) return "";
    if (KFWeap_HealerBase(W) != None)
        return W.MagazineCapacity[0] > 0 ? "CHARGE " $ (100 * Max(W.AmmoCount[0], 0) / W.MagazineCapacity[0]) $ "%" : "";
    if (!W.UsesAmmo()) return "";
    if (AmmoShare(W, Fill) == 0) return "EMPTY";
    return LoadedLabel(W) $ " / " $ W.GetSpareAmmoForHUD();
}

simulated function string PairAmmoLine(GridCell Cell)
{
    local KFWeapon A, B;
    if (Cell.Pair == None) return AmmoLine(Choices[Cell.Choice].Item);
    A = Cell.Pair.Members[0]; B = Cell.Pair.Members[1];
    if (A == None || B == None) return "";
    return string(Max(A.AmmoCount[0], 0) + Max(B.AmmoCount[0], 0)) $ " / " $ Cell.Pair.SharedReserve();
}

simulated function string ToolTitle(int Tool)
{
    switch (Tool)
    {
    case ToolDrop: return "DROP";
    case ToolDosh: return "DOSH";
    case ToolShare: return "SHARE GEAR";
    }
    return "MIC";
}

simulated function string ToolDetail(int Tool, int H)
{
    local KFWeapon W;
    switch (Tool)
    {
    case ToolDrop:
        if (H >= 0) W = InputOwner.DroppableWeapon(H);
        return W != None ? W.GetHumanReadableName() : "HELD GUN";
    case ToolDosh: return InputOwner.HasDosh() ? "TOSS ONE" : "NONE";
    case ToolShare: return "PICKUP: " $ (InputOwner.Bridge.bAllowOtherWeaponPickup ? "ON" : "OFF");
    }
    return class'VRPlayerAudio'.static.MicLabel();
}

simulated function string DropLabelFor(int H)
{
    local KFWeapon W;
    W = InputOwner.DroppableWeapon(H);
    if (W != None) return "DROP" @ W.GetHumanReadableName();
    return "DROP: NOTHING DROPPABLE";
}

// What hand H's trigger would do, for the panel's header.
simulated function string GridLabel(int H)
{
    local int Index;
    local GridCell Cell;
    local KFWeapon W;
    if (GridHover[H] == NextSlot) return "NEXT PAGE (" $ ((GridPage + 1) % GridPageCount() + 1) $ " OF " $ GridPageCount() $ ")";
    Index = SlotCell(GridHover[H]);
    if (Index < 0) return "";
    Cell = Cells[Index];
    if (Cell.Kind == GridOpenHand) return "EMPTY HAND";
    if (Cell.Kind == GridTool)
    {
        if (Cell.Choice == ToolDrop) return DropLabelFor(H);
        if (Cell.Choice == ToolDosh) return InputOwner.HasDosh() ? "DROP DOSH" : "DROP DOSH: NONE";
        if (Cell.Choice == ToolShare) return "SHARE GEAR: " $ (InputOwner.Bridge.bAllowOtherWeaponPickup ? "ON" : "OFF");
        return "MIC: " $ class'VRPlayerAudio'.static.MicLabel();
    }
    if (Cell.Kind == GridSettings) return SettingsTitle(Cell.Choice);
    if (Cell.Partner >= 0 && GridHalf[H] == 1) return "PAIR:" @ WeaponName(Choices[Cell.Choice].Item, true);
    W = GridItem(Cell.Partner >= 0 ? SingleChoice(Cell, H) : Cell.Choice);
    if (W == None) return "--";
    if (!Available(W, H)) return "OCCUPIED:" @ WeaponName(W, Cell.Partner >= 0);
    return WeaponName(W, Cell.Partner >= 0);
}

simulated function string GridDetail(int H)
{
    local int Index;
    local GridCell Cell;
    Index = SlotCell(GridHover[H]);
    if (Index < 0 || Cells[Index].Kind != GridWeapon) return "";
    Cell = Cells[Index];
    if (Cell.Partner >= 0 && GridHalf[H] == 1) return PairAmmoLine(Cell);
    return AmmoLine(GridItem(Cell.Partner >= 0 ? SingleChoice(Cell, H) : Cell.Choice));
}

// An armed squeeze holds that hand's choice, and the square identities it
// refers to, until the click resolves (the wheel's confirmation freeze).
function bool RayFrozen(int H)
{
    local float Value;
    if (!RayHand(H)) return false;
    if (InputOwner.InputState[H].bSelectorConfirmPending) return true;
    Value = H == 0 ? InputOwner.Bridge.LeftTriggerValue : InputOwner.Bridge.RightTriggerValue;
    if (InputOwner.InputState[H].bSelectorTriggerArmed && Value > 0.3) return true;
    // Hold grip confirms with the grip too, so its squeeze freezes as well.
    Value = H == 0 ? InputOwner.Bridge.LeftGripValue : InputOwner.Bridge.RightGripValue;
    return !InputOwner.Bridge.bToggleGrip && InputOwner.InputState[H].bSelectorGripArmed && Value > 0.3;
}

// Simulation tick only, once per hand whose ray is on this panel.
function ReadGrid(int H, bool bHoldCursor)
{
    local int OldSlot, OldHalf, Other;
    if (!bHoldCursor && !RayFrozen(0) && !RayFrozen(1)) { RefreshChoices(); BuildCells(); }
    else if (Cells.Length == 0) BuildCells();
    GridPage = Clamp(GridPage, 0, GridPageCount() - 1);
    for (Other = 0; Other < 2; ++Other)
        if (!RayHand(Other) && (GridHover[Other] != -1 || GridOnPanel[Other] != 0)) ResetRay(Other);
    if (H >= 0 && H < 2 && RayHand(H) && !bHoldCursor)
    {
        OldSlot = GridHover[H]; OldHalf = GridHalf[H];
        UpdateRay(H);
        if (GridHover[H] != -1 && (GridHover[H] != OldSlot || GridHalf[H] != OldHalf))
        {
            InputOwner.Grenade.Pulse(H, 0.08, 0.018);
            HoverTime = WorldInfo.RealTimeSeconds;
            GridHoverTime[H] = HoverTime;
        }
    }
    UpdateGridKey();
}

function UpdateRay(int H)
{
    local vector Hit;
    local float PX, PY, Now, Alpha, LX, LY, Sum;
    local int Slot, Old, OldHalf, Index;
    Now = WorldInfo.RealTimeSeconds;
    if (!RayPlaneHit(H, Hit, PX, PY) || PX < 0 || PX > 768 || PY < 0 || PY > 768)
    {
        // Off the panel: no choice, and a trigger click cancels.
        GridOnPanel[H] = 0; GridHover[H] = -1; GridHalf[H] = 0; GridRayTime[H] = 0;
        return;
    }
    // Smoothed like the wheel cursor (35 ms, real time) so tremor cannot
    // step across a border.
    Alpha = (GridOnPanel[H] != 0 && GridRayTime[H] > 0)
        ? 1.0 - Exp(-FMax(0, Now - GridRayTime[H]) / CursorSmoothing) : 1.0;
    GridX[H] += (PX - GridX[H]) * Alpha; GridY[H] += (PY - GridY[H]) * Alpha;
    GridRayTime[H] = Now; GridOnPanel[H] = 1;
    // Anywhere on the panel counts: the header and borders clamp to the
    // nearest square.
    PX = FClamp(GridX[H], GridLeft, GridLeft + GridColumns * CellSize - 1);
    PY = FClamp(GridY[H], GridTop, GridTop + GridRows * CellSize - 1);
    Old = GridHover[H]; OldHalf = GridHalf[H];
    if (Old == NextSlot) Old = GridColumns * GridRows - 1;
    if (Old >= 0 && PX >= SlotLeft(Old) - CellHysteresis && PX < SlotLeft(Old) + CellSize + CellHysteresis
        && PY >= SlotTop(Old) - CellHysteresis && PY < SlotTop(Old) + CellSize + CellHysteresis)
        Slot = Old;
    else Slot = Clamp(int((PY - GridTop) / CellSize), 0, GridRows - 1) * GridColumns
        + Clamp(int((PX - GridLeft) / CellSize), 0, GridColumns - 1);
    Index = SlotCell(Slot);
    GridHalf[H] = 0;
    if (Index == -1) { GridHover[H] = -1; return; }
    if (Index == NextSlot) { GridHover[H] = NextSlot; return; }
    GridHover[H] = Slot;
    if (Cells[Index].Kind == GridWeapon && Cells[Index].Partner >= 0)
    {
        // Split along the top-right to bottom-left diagonal: the top-left
        // triangle is the pair, the bottom-right one a single pistol.
        LX = FClamp((PX - SlotLeft(Slot)) / CellSize, 0, 1);
        LY = FClamp((PY - SlotTop(Slot)) / CellSize, 0, 1);
        Sum = LX + LY;
        GridHalf[H] = Sum < 1 ? 1 : 2;
        if (Slot == Old && OldHalf > 0 && Abs(Sum - 1) < DiagonalHysteresis) GridHalf[H] = OldHalf;
    }
}

function UpdateGridKey()
{
    local string NewKey;
    local int I, H;
    local KFWeapon W;
    local Texture2D Icon;
    NewKey = "G" @ GridPage @ Cells.Length @ Choices.Length @ InputOwner.HasDosh()
        @ (class'VRWorldWeaponPolicy'.static.Enabled() && InputOwner.Bridge.bWorldWeaponDrops)
        @ InputOwner.Bridge.bAllowOtherWeaponPickup @ class'VRPlayerAudio'.static.MicLabel()
        @ InputOwner.Inventory.Registry.HandRevision[0] @ InputOwner.Inventory.Registry.HandRevision[1];
    for (H = 0; H < 2; ++H)
    {
        NewKey @= RayHand(H) @ GridHover[H] @ GridHalf[H] @ GridOnPanel[H] @ InputOwner.SelectionMessage[H];
        // The pointing dot redraws in 4 px steps.
        if (GridOnPanel[H] != 0) NewKey @= int(GridX[H] / 4) @ int(GridY[H] / 4);
    }
    for (I = 0; I < Cells.Length; ++I)
        NewKey @= Cells[I].Kind $ ":" $ Cells[I].Choice $ ":" $ Cells[I].Partner $ ":" $ string(Cells[I].Pair);
    // Ammunition, location and async icon content redraw an open panel too.
    for (I = 0; I < Choices.Length; ++I)
    {
        W = Choices[I].Item;
        NewKey @= string(W);
        if (W == None) continue;
        NewKey @= W.GetTotalAmmoAmount(0) @ W.AmmoCount[0] @ LocationLabel(W) @ HeldMark(W) @ W.WeaponContentLoaded;
        Icon = WeaponIcon(W);
        NewKey @= string(Icon);
        if (Icon != None) NewKey @= Icon.SizeX @ Icon.SizeY @ Icon.ResidentMips;
    }
    for (I = 0; I < Cells.Length; ++I)
        if (Cells[I].Pair != None) NewKey @= Cells[I].Pair.Revision @ Cells[I].Pair.TotalRounds() @ Cells[I].Pair.SharedReserve();
    if (ContentKey != NewKey) { ContentKey = NewKey; Display.bNeedsUpdate = true; }
}

// Hand H's trigger click. The result tells VRDualHandInput.ConfirmSelector
// whether to keep the menu, close this hand's, or close the whole menu.
function int CommitGrid(int H)
{
    local int Slot, Index, Target;
    local GridCell Cell;
    local VRHandSelector Selector;
    if (H < 0 || H > 1 || !RayHand(H)) return GridKeep;
    Slot = GridHover[H];
    if (Slot == NextSlot)
    {
        GridPage = (GridPage + 1) % GridPageCount();
        ResetRay(0); ResetRay(1);
        InputOwner.Inventory.Pulse(H);
        return GridKeep;
    }
    // Off the panel cancels, as the wheel's centre does; an empty square on it
    // does nothing.
    if (Slot < 0) return GridOnPanel[H] != 0 ? GridKeep : GridCloseAll;
    Index = SlotCell(Slot);
    if (Index < 0) return GridKeep;
    Cell = Cells[Index];
    if (Cell.Kind == GridOpenHand) return GridDraw(H, None, -1);
    if (Cell.Kind == GridTool) return CommitTool(H, Cell.Choice);
    if (Cell.Kind == GridSettings)
    {
        // The page opens on the choosing hand's own selector, as the VR menu
        // opens it; a shared menu gives up the other hand.
        Selector = InputOwner.Selectors[H];
        if (Selector == None) return GridKeep;
        if (InputOwner.SharedGrid()) InputOwner.CloseSelector(1 - H);
        Selector.EnterPage(Cell.Choice);
        InputOwner.ModeFeedback(H, true);
        return GridKeep;
    }
    if (Cell.Partner >= 0 && GridHalf[H] == 1) return GridPair(H, Cell);
    Target = Cell.Partner >= 0 ? SingleChoice(Cell, H) : Cell.Choice;
    return GridDraw(H, GridItem(Target), Target);
}

// A calibration page in place of the grid, measured from the hand's pose now.
function EnterPage(int NewPage)
{
    OpeningHandPosition = InputOwner.Bridge.Hands[Hand].Position - InputOwner.Bridge.Human.Location;
    OpeningAim = RawAim();
    MenuPage = NewPage; bUtilities = false; HoverHand = -1; HoverRow = -1;
    OpenTime = WorldInfo.RealTimeSeconds; HoverTime = 0; CollapseStart = 0;
    ContentKey = "";
    InputOwner.Bridge.Hands[Hand].bTriggerArmed = false;
}

function int CommitTool(int H, int Tool)
{
    if (Tool == ToolDrop) return InputOwner.DropHeldWeapon(H) ? GridCloseHand : GridKeep;
    // Stays open so repeated clicks toss more, like tapping stock B.
    if (Tool == ToolDosh) { InputOwner.TossDosh(H); return GridKeep; }
    if (Tool == ToolShare)
    {
        InputOwner.Bridge.bAllowOtherWeaponPickup = !InputOwner.Bridge.bAllowOtherWeaponPickup;
        InputOwner.Bridge.SavePreferences();
        InputOwner.ModeFeedback(H, true);
        ContentKey = "";
        return GridKeep;
    }
    class'VRPlayerAudio'.static.ToggleMute(InputOwner.Bridge.PC);
    ContentKey = "";
    return GridKeep;
}

function RefuseGrid(int H, string Message)
{
    InputOwner.SelectionMessage[H] = Message;
    InputOwner.ModeFeedback(H, false);
}

// Hold grip: an item drawn without hand H's grip squeezed (a trigger pick, or
// the other hand of a pair) stays until that hand's first squeeze and release,
// as a quick swap does, instead of dropping because the grip is open.
function bool WaitForGrip(int H)
{
    return !InputOwner.Bridge.bToggleGrip && GripConfirmHand != H;
}

// One item (or None for EMPTY HAND) into hand H, with the wheel's checks.
function int GridDraw(int H, KFWeapon W, int ChoiceAt)
{
    if (ChoiceAt >= 0 && W == None) { RefuseGrid(H, "ITEM GONE"); return GridKeep; }
    // Never silently substitute the other pistol when this one is occupied.
    if (W != None && !Available(W, H)) { RefuseGrid(H, "OTHER HAND HOLDS IT"); return GridKeep; }
    if (W != None && !InputOwner.Inventory.CanDraw(W)
        && class'VRWeaponPair'.static.MemberClassFor(KFWeap_DualBase(W)) == None)
    { RefuseGrid(H, "ITEM NOT READY"); return GridKeep; }
    if (!InputOwner.Inventory.Draw(H, W, W != None && KFWeap_DualBase(W) != None && ChoiceAt >= 0,
        ChoiceAt >= 0 ? Choices[ChoiceAt].StockMember : 0, W != None && WaitForGrip(H)))
    { RefuseGrid(H, "DRAW REFUSED"); return GridKeep; }
    InputOwner.SelectionMessage[H] = "";
    InputOwner.Bridge.Hands[H].bTriggerArmed = false;
    InputOwner.InputState[H].bUpperArmed = false;
    InputOwner.RefreshWeapon(H);
    InputOwner.Inventory.PlaceAll();
    InputOwner.ModeFeedback(H, true);
    return GridCloseHand;
}

// The pair triangle: one pistol in each hand, whichever trigger chose it.
// Each goes through the same single draw as picking it with that hand.
function int GridPair(int H, GridCell Cell)
{
    local KFWeapon First, Second, W;
    local int FirstChoice, SecondChoice, Swap;
    local bool FirstDrawn, SecondDrawn;
    if ((InputOwner.Bridge.NativeValidMask & (1 << (1 - H))) == 0) { RefuseGrid(H, "OTHER HAND NOT TRACKED"); return GridKeep; }
    if (Cell.Pair == None)
    {
        // A stock dual not yet split: its conversion draws one member into
        // this hand and the other into the other hand once that hand is empty.
        W = GridItem(Cell.Choice);
        if (W == None) { RefuseGrid(H, "ITEM GONE"); return GridKeep; }
        if ((InputOwner.Inventory.Registry.GetPrimary(1 - H) != None || InputOwner.Inventory.Registry.GetSupport(1 - H) != None)
            && !InputOwner.Inventory.ReleaseHand(1 - H))
        { RefuseGrid(H, "OTHER HAND IS BUSY"); return GridKeep; }
        if (!InputOwner.Inventory.Draw(H, W, false, 0, WaitForGrip(H))) { RefuseGrid(H, "DRAW REFUSED"); return GridKeep; }
        FinishPair(H);
        return GridCloseAll;
    }
    FirstChoice = Cell.Choice; SecondChoice = Cell.Partner;
    // Keep a pistol in the hand that already holds it.
    if (HeldHand(Choices[FirstChoice].Item) == 1 - H || HeldHand(Choices[SecondChoice].Item) == H)
    { Swap = FirstChoice; FirstChoice = SecondChoice; SecondChoice = Swap; }
    First = GridItem(FirstChoice); Second = GridItem(SecondChoice);
    if (First == None || Second == None) { RefuseGrid(H, "ITEM GONE"); return GridKeep; }
    if (!Available(First, H) || !Available(Second, 1 - H)) { RefuseGrid(H, "PAIR: A PISTOL IS BUSY"); return GridKeep; }
    FirstDrawn = InputOwner.Inventory.Draw(H, First, false, 0, WaitForGrip(H));
    SecondDrawn = InputOwner.Inventory.Draw(1 - H, Second, false, 0, WaitForGrip(1 - H));
    if (!FirstDrawn && !SecondDrawn) { RefuseGrid(H, "PAIR NOT READY"); return GridKeep; }
    FinishPair(H);
    if (!FirstDrawn || !SecondDrawn) InputOwner.SelectionMessage[H] = "ONE PISTOL NOT READY";
    return GridCloseAll;
}

function FinishPair(int H)
{
    InputOwner.SelectionMessage[0] = ""; InputOwner.SelectionMessage[1] = "";
    InputOwner.Bridge.Hands[0].bTriggerArmed = false; InputOwner.Bridge.Hands[1].bTriggerArmed = false;
    InputOwner.InputState[H].bUpperArmed = false;
    InputOwner.RefreshWeapon(0); InputOwner.RefreshWeapon(1);
    InputOwner.Inventory.PlaceAll();
    InputOwner.ModeFeedback(0, true); InputOwner.ModeFeedback(1, true);
}

// Presentation only: the beam from hand H to the panel plane, or a short stub
// when it points away from it.
simulated function PlaceBeam(int H, StaticMeshComponent Beam)
{
    local vector Origin, Direction, Hit, Scale3D;
    local float PX, PY, Length;
    if (Beam == None) return;
    if (RayMaterial == None || !UsesGrid() || CollapseStart > 0 || !RayHand(H)
        || (InputOwner.Bridge.NativeValidMask & (1 << H)) == 0)
    { Beam.SetHidden(true); return; }
    if (!bRayDrawn && RayTexture != None) RayTexture.bNeedsUpdate = true;
    Origin = InputOwner.Bridge.Hands[H].Position;
    Direction = RayDirection(H);
    Length = 30;
    if (RayPlaneHit(H, Hit, PX, PY)) Length = FClamp(VSize(Hit - Origin), 1, 300);
    Beam.SetTranslation(Origin + Direction * Length * 0.5);
    Beam.SetRotation(rotator(Direction));
    Scale3D.X = Length / 256.0;
    Scale3D.Y = BeamWidth / 256.0;
    Scale3D.Z = Scale3D.Y;
    Beam.SetScale3D(Scale3D);
    Beam.SetHidden(false);
    Beam.ForceUpdate(true);
}

simulated function Frame(Canvas C, float X, float Y, float Width, float Height, float Thickness, color Tint)
{
    Box(C, X, Y, Width, Thickness, Tint);
    Box(C, X, Y + Height - Thickness, Width, Thickness, Tint);
    Box(C, X, Y, Thickness, Height, Tint);
    Box(C, X + Width - Thickness, Y, Thickness, Height, Tint);
}

// A weapon silhouette fitted inside Width x MaxHeight around (X, Y), drawn as
// the wheel draws it.
simulated function GridIcon(Canvas C, Texture2D Icon, float X, float Y, float Width, float MaxHeight, color Tint)
{
    local float Height;
    if (Icon == None || Icon.SizeX <= 0 || Icon.SizeY <= 0) return;
    Height = Width * float(Icon.SizeY) / FMax(1, Icon.SizeX);
    if (Height > MaxHeight) { Width *= MaxHeight / Height; Height = MaxHeight; }
    C.SetPos((X - Width * 0.5) * PixelScale, (Y - Height * 0.5) * PixelScale);
    C.DrawColor = Tint;
    C.DrawTile(Icon, Width * PixelScale, Height * PixelScale, 0, 0, Icon.SizeX, Icon.SizeY,
        MakeLinearColor(LinearChannel(Tint.R), LinearChannel(Tint.G), LinearChannel(Tint.B), float(Tint.A) / 255.0),
        false, BLEND_Translucent);
}

// "L" / "R": the hand already holding this item.
simulated function HeldBadge(Canvas C, float X, float Y, string Mark)
{
    if (Mark == "") return;
    Box(C, X, Y, 8 + 16 * Len(Mark), 22, Red);
    Text(C, Mark, X + 4, Y + 2, 16 * Len(Mark), 18, MakeColor(255,255,255,255), true);
}

// Which ray hands hover this slot: bit 1 left, bit 2 right. Half picks one
// triangle of a split square (0 any).
simulated function int SlotHovered(int Slot, optional int Half)
{
    local int H, Mask;
    for (H = 0; H < 2; ++H)
        if (RayHand(H) && GridHover[H] == Slot && (Half == 0 || GridHalf[H] == Half)) Mask = Mask | (1 << H);
    return Mask;
}

simulated function float HoverPop(int Mask)
{
    local float Latest;
    if ((Mask & 1) != 0) Latest = GridHoverTime[0];
    if ((Mask & 2) != 0) Latest = FMax(Latest, GridHoverTime[1]);
    return FClamp((WorldInfo.RealTimeSeconds - Latest) / PopSeconds, 0, 1);
}

simulated function color GridTint(bool Usable, bool Hovered, bool Empty)
{
    local color Tint;
    Tint = Usable ? Ink : Muted;
    // An empty gun stays selectable but fades back.
    if (Empty) Tint.A = 90;
    if (Hovered) Tint = Usable ? MakeColor(255,255,255,255) : Red;
    return Tint;
}

simulated function bool UsableBy(KFWeapon W)
{
    local int H;
    if (W == None) return true;
    for (H = 0; H < 2; ++H)
        if (RayHand(H) && Available(W, H)) return true;
    return false;
}

simulated function RenderGridCell(Canvas C, int Slot, int Index, float X, float Y)
{
    local GridCell Cell;
    local KFWeapon W;
    local float CX, Pop;
    local int Mask, DetailHand;
    local color Tint, Fill;
    local bool Empty;
    local string Mark, Where;
    CX = X + CellSize * 0.5;
    Mask = SlotHovered(Slot);
    Box(C, X + 4, Y + 4, CellSize - 8, CellSize - 8, Backing);
    if (Index == NextSlot)
    {
        if (Mask != 0) SpraySlash(C, CX, Y + 62, 0.42 + 0.2 * BackOut(HoverPop(Mask)));
        Tint = GridTint(true, Mask != 0, false);
        Text(C, ">>", X + 40, Y + 30, 70, 50, Tint, true);
        Text(C, "PAGE " $ (GridPage + 1) $ "/" $ GridPageCount(), X + 10, Y + 104, CellSize - 20, 20, Mask != 0 ? Tint : Muted, true);
        if (Mask != 0) Frame(C, X + 4, Y + 4, CellSize - 8, CellSize - 8, 3, Red);
        return;
    }
    Cell = Cells[Index];
    if (Cell.Kind == GridWeapon && Cell.Partner >= 0)
    {
        RenderPairCell(C, Slot, Cell, X, Y);
        return;
    }
    Pop = HoverPop(Mask);
    if (Mask != 0) SpraySlash(C, CX, Y + 56, 0.42 + 0.2 * BackOut(Pop));
    if (Cell.Kind == GridWeapon)
    {
        W = GridItem(Cell.Choice);
        Empty = AmmoShare(W, Fill) == 0;
        Tint = GridTint(UsableBy(W), Mask != 0, Empty);
        GridIcon(C, WeaponIcon(W), CX, Y + 56, (CellSize - 28) * (Mask != 0 ? 1 + 0.1 * Sin(Pi * Pop) : 1.0), 66, Tint);
        Text(C, WeaponName(W, false), X + 8, Y + 98, CellSize - 16, 20, Tint, true);
        Text(C, AmmoLine(W), X + 8, Y + 121, CellSize - 16, 15, Empty ? Red : Muted, true);
        Mark = HeldMark(W);
        HeldBadge(C, X + CellSize - 20 - 16 * Len(Mark), Y + 10, Mark);
        Where = LocationLabel(W);
        if (Where == "GROUND" || Where == "OUT") Text(C, Where, X + 10, Y + 10, 70, 14, Muted);
    }
    else if (Cell.Kind == GridOpenHand)
    {
        Tint = GridTint(true, Mask != 0, false);
        OpenHandIcon(C, CX, Y + 50, Tint);
        Text(C, "EMPTY HAND", X + 8, Y + 104, CellSize - 16, 20, Tint, true);
    }
    else if (Cell.Kind == GridTool)
    {
        Tint = GridTint(Cell.Choice != ToolDosh || InputOwner.HasDosh(), Mask != 0, false);
        DetailHand = Mask == 2 ? 1 : (Mask == 1 ? 0 : Hand);
        Text(C, ToolTitle(Cell.Choice), X + 10, Y + 40, CellSize - 20, 30, Tint, true);
        Text(C, ToolDetail(Cell.Choice, DetailHand), X + 8, Y + 98, CellSize - 16, 17, Mask != 0 ? Tint : Muted, true);
    }
    else
    {
        Tint = GridTint(true, Mask != 0, false);
        Text(C, SettingsTitle(Cell.Choice), X + 8, Y + 44, CellSize - 16, 24, Tint, true);
        Text(C, "SETTINGS", X + 8, Y + 98, CellSize - 16, 16, Muted, true);
    }
    if (Mask != 0) Frame(C, X + 4, Y + 4, CellSize - 8, CellSize - 8, 3, Red);
}

// Two identical pistols: the top-left triangle draws both overlapped (the
// pair), the bottom-right one a single pistol.
simulated function RenderPairCell(Canvas C, int Slot, GridCell Cell, float X, float Y)
{
    local KFWeapon A, B;
    local int PairMask, SingleMask, I;
    local color PairTint, SingleTint, Fill, Diagonal;
    local bool Empty;
    local Texture2D Icon;
    local string Mark;
    A = GridItem(Cell.Choice); B = GridItem(Cell.Partner);
    if (A == None) A = B;
    if (B == None) B = A;
    PairMask = SlotHovered(Slot, 1);
    SingleMask = SlotHovered(Slot, 2);
    Empty = AmmoShare(A, Fill, Cell.Pair) == 0;
    PairTint = GridTint(true, PairMask != 0, Empty);
    SingleTint = GridTint(UsableBy(A) || UsableBy(B), SingleMask != 0, Empty);
    Icon = WeaponIcon(A);
    if (PairMask != 0) SpraySlash(C, X + 50, Y + 44, 0.3 + 0.14 * BackOut(HoverPop(PairMask)));
    if (SingleMask != 0) SpraySlash(C, X + CellSize - 46, Y + 80, 0.3 + 0.14 * BackOut(HoverPop(SingleMask)));
    // The diagonal, three pixels wide.
    Diagonal = (PairMask != 0 || SingleMask != 0) ? Red : MakeColor(96,94,89,255);
    for (I = -1; I <= 1; ++I)
        Line(C, X + CellSize - 6 + I, Y + 6, X + 6 + I, Y + CellSize - 6, Diagonal);
    // Pair: the back pistol offset up-left of the front one.
    GridIcon(C, Icon, X + 38, Y + 30, 64, 34, MakeColor(PairTint.R, PairTint.G, PairTint.B, PairTint.A * 3 / 5));
    GridIcon(C, Icon, X + 54, Y + 46, 64, 34, PairTint);
    Text(C, "PAIR", X + 10, Y + 70, 56, 15, PairMask != 0 ? PairTint : Muted);
    // Single.
    GridIcon(C, Icon, X + CellSize - 46, Y + 74, 70, 34, SingleTint);
    Text(C, PairAmmoLine(Cell), X + 52, Y + 98, CellSize - 60, 14, Empty ? Red : Muted, false, true);
    Text(C, WeaponName(A, true), X + 36, Y + 116, CellSize - 44, 18, SingleTint, false, true);
    Mark = HeldMark(A);
    if (B != A && HeldMark(B) != "" && HeldMark(B) != Mark) Mark $= HeldMark(B);
    HeldBadge(C, X + CellSize - 20 - 16 * Len(Mark), Y + 30, Mark);
    if (PairMask != 0 || SingleMask != 0) Frame(C, X + 4, Y + 4, CellSize - 8, CellSize - 8, 3, Red);
}

simulated function RenderGrid(Canvas C)
{
    local int Slot, Index, H, Count;
    local float Now, Burst, Size, X, Y;
    local string Label;
    local bool Labelled;
    Now = WorldInfo.RealTimeSeconds;
    // Smoke behind the whole panel, then the wheel's opening spray ring.
    SprayTile(C, 0, 0, 768, 768, 0, 256, 256, 256, MakeColor(0,0,0,255));
    Burst = (Now - OpenTime) / BurstSeconds;
    if (Burst >= 0 && Burst < 1)
    {
        Size = 300 + 460 * (1 - Square(1 - Burst));
        SprayTile(C, 384 - Size * 0.5, 384 - Size * 0.5, Size, Size, 256, 256, 256, 256,
            MakeColor(SlashRed.R, SlashRed.G, SlashRed.B, int(215 * (1 - Burst))));
    }
    for (Slot = 0; Slot < GridColumns * GridRows; ++Slot)
    {
        Index = SlotCell(Slot);
        if (Index == -1) continue;
        RenderGridCell(C, Slot, Index, SlotLeft(Slot), SlotTop(Slot));
    }
    // Header: each live ray's choice on its own side, or whose menu this is.
    for (H = 0; H < 2; ++H)
        if (RayHand(H)) ++Count;
    for (H = 0; H < 2; ++H)
    {
        if (!RayHand(H)) continue;
        Label = GridLabel(H);
        if (Label == "") continue;
        Labelled = true;
        X = (Count > 1 && H == 1) ? 392 : 14;
        Text(C, (Count > 1 ? (H == 0 ? "L: " : "R: ") : "") $ Label, X, 8, Count > 1 ? 362 : 740, 30, Ink, Count == 1);
        Text(C, GridDetail(H), X, 42, Count > 1 ? 362 : 740, 22, Muted, Count == 1);
        SprayTile(C, Count > 1 ? X : 284.0, 68, 200, 8, 0, 192, 512, 48, SlashRed);
    }
    if (!Labelled)
        Text(C, Count > 1 ? "BOTH HANDS" : (Hand == 0 ? "LEFT HAND" : "RIGHT HAND"), 234, 24, 300, 30, HandInk, true);
    // Footer.
    Text(C, Count > 1 ? "LEFT TRIGGER: LEFT HAND   RIGHT TRIGGER: RIGHT HAND" : "POINT, THEN PULL AND RELEASE THE TRIGGER",
        64, 684, 600, 16, Muted, true);
    if (GridPageCount() > 1) Text(C, string(GridPage + 1) $ " / " $ GridPageCount(), 680, 684, 74, 16, Muted, false, true);
    for (H = 0; H < 2; ++H)
        if (RayHand(H) && InputOwner.SelectionMessage[H] != "")
            Text(C, InputOwner.SelectionMessage[H], Count > 1 ? ((H == 1) ? 392 : 14) : 144, 712,
                Count > 1 ? 362 : 480, 22, Red, Count == 1);
    // Where each ray meets the panel.
    for (H = 0; H < 2; ++H)
    {
        if (!RayHand(H) || GridOnPanel[H] == 0) continue;
        X = FClamp(GridX[H], 8, 760); Y = FClamp(GridY[H], 8, 760);
        Box(C, X - 8, Y - 8, 16, 16, MakeColor(255,255,255,230));
        Box(C, X - 5, Y - 5, 10, 10, Red);
        if (Count > 1) Text(C, H == 0 ? "L" : "R", X + 10, Y - 10, 20, 20, MakeColor(255,255,255,255));
    }
}

simulated event Tick(float DeltaTime)
{
    if (InputOwner == None || InputOwner.Bridge == None || InputOwner.Bridge.bDeleteMe)
    { Destroy(); return; }
    if (WorldInfo.RealTimeSeconds - LastPlacement > 0.25) HideSelector();
}

simulated event Destroyed()
{
    if (Display != None) { Display.Render = None; Display.bNeedsUpdate = false; }
    if (RayTexture != None) { RayTexture.Render = None; RayTexture.bNeedsUpdate = false; }
    InputOwner = None;
    Super.Destroyed();
}

// A held gun's loaded count as its runtime reads it (realistic ammo: "14+1").
function string LoadedLabel(KFWeapon W)
{
    local VRWeaponRuntime R;
    R = InputOwner.Inventory.Registry.FindItem(W);
    return R != None ? R.AmmoCountLabel() : string(Max(W.AmmoCount[0], 0));
}

simulated function string ConfirmationHint()
{
    if (HoverRow < 0) return "POINT TO SELECT";
    return (bUtilities || MenuPage != 0) ? "TRIGGER TO SELECT" : "GRIP TO GRAB";
}

defaultproperties
{
    RemoteRole=ROLE_None
    bHidden=false
    bCollideActors=false
    bBlockActors=false
    bProjTarget=false
    TickGroup=TG_PostUpdateWork
    Ink=(R=230,G=231,B=227,A=255)
    Muted=(R=151,G=157,B=158,A=255)
    Red=(R=188,G=38,B=34,A=255)
    Backing=(R=16,G=20,B=22,A=70)
    HandInk=(R=193,G=39,B=31,A=255)
    SlashRed=(R=168,G=32,B=26,A=235)
    HealCharge=(R=95,G=182,B=214,A=255)
    AmmoLow=(R=224,G=160,B=48,A=255)
    SlashRotation=(Pitch=0,Yaw=-2548,Roll=0)
    GripConfirmHand=-1
    CollapseHand=-1
    Begin Object Class=StaticMeshComponent Name=SelectorSurface
        StaticMesh=StaticMesh'EngineMeshes.Cube'
        HiddenGame=true
        DepthPriorityGroup=SDPG_World
        CastShadow=false
        bCastDynamicShadow=false
        bAcceptsLights=false
        bAcceptsDecals=false
        CollideActors=false
        BlockActors=false
        BlockZeroExtent=false
        BlockNonZeroExtent=false
        BlockRigidBody=false
    End Object
    Surface=SelectorSurface
    Components.Add(SelectorSurface)
    Begin Object Class=StaticMeshComponent Name=LeftRayBeam
        StaticMesh=StaticMesh'EngineMeshes.Cube'
        HiddenGame=true
        DepthPriorityGroup=SDPG_World
        CastShadow=false
        bCastDynamicShadow=false
        bAcceptsLights=false
        bAcceptsDecals=false
        CollideActors=false
        BlockActors=false
        BlockZeroExtent=false
        BlockNonZeroExtent=false
        BlockRigidBody=false
    End Object
    RayBeamLeft=LeftRayBeam
    Components.Add(LeftRayBeam)
    Begin Object Class=StaticMeshComponent Name=RightRayBeam
        StaticMesh=StaticMesh'EngineMeshes.Cube'
        HiddenGame=true
        DepthPriorityGroup=SDPG_World
        CastShadow=false
        bCastDynamicShadow=false
        bAcceptsLights=false
        bAcceptsDecals=false
        CollideActors=false
        BlockActors=false
        BlockZeroExtent=false
        BlockNonZeroExtent=false
        BlockRigidBody=false
    End Object
    RayBeamRight=RightRayBeam
    Components.Add(RightRayBeam)
}
