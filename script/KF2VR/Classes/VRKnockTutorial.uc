// "Show it on me" for the TWO GUNS knocks (menu rows 4 and 5). Fixed demo
// guns, built fresh from their stock first-person rigs in their own skins, are
// held by copies of the player's own hand model in its own material, posed by the gun's idle clip exactly
// as a held gun poses its bound hand and placed where the presenter would put
// that gun: its authored wrist on the tracked controller, its root on the
// controller's (fitted) aim. A left-hand group is the right-hand one mirrored
// through the gun's root XZ plane, which is what the presenter's mirrored grip
// does for a pistol. Each loop starts from, and returns to, the live hands.
//
//   Row 4 alternates two parts: two 9mm pistols, the striking grip's heel on
//   the back of the other's slide, which drops its magazine; and two .500
//   revolvers, the heel on the blinking dot under the other's muzzle, which
//   swings its cylinder out (the opening sampled from its own reload clip).
//   Row 5: a Desert Eagle in the gun hand knocked back, side on, into the
//   real chest zone, outlined brightly; it holds, the zone flashes, the
//   magazine drops.
//
// While it plays every real hand visual is hidden at the actor level: the root
// bridge (free hands, reload props, rings, chest and muzzle marks), each
// presenter (its bound hands' ghost, rigs) and laser, and each held weapon.
// The presenters and the HUD readouts read VRHandsBridge.TutorialHidesHands
// and do not show them again; the ghosts live on their own stage actor. The
// session UI ticks it from the viewport update, which runs while a solo game
// is paused. Every exit goes through Finish, which puts back exactly what was
// changed.
class VRKnockTutorial extends Object;

const CYCLE = 2.5;
// The chest zone's outline, as VRDualHandInput.CHEST_BARS.
const ZONE_BARS = 14;
const SPARKS = 6;
const GROUPS = 4;
const CYL_PARTS = 9;

var VRHandsBridge Bridge;
var VRDualHandInput Input;
var VRKnockTutorialStage Stage;
var int Mode;              // 4 the other gun knocks, 5 the chest knocks
var bool bActive;
var float StartedAt;
var int Loops, LoopIndex, PrevButtons;

// Row 4's parts in play order: kind 0 the slide knock, 1 the muzzle knock;
// PartBase is the part's first group (group = base + hand).
var int PartCount, PartKind[2], PartBase[2], CurrentPart;
var int StrikeHand, KnockHand;

// One group: a fixed gun and the ghost hand holding it.
var byte GroupUsed[GROUPS], Mirrored[GROUPS], Tidy[GROUPS], PoseChecked[GROUPS];
var int GroupHand[GROUPS], GroupPart[GROUPS];
var class<KFWeapon> GroupClass[GROUPS];
var KFSkeletalMeshComponent GunMesh[GROUPS], HandMesh[GROUPS];
var name RootBone[GROUPS];
// The gun's root bone with the component at the origin, unturned, scale 1.
var vector RootP0[GROUPS];
var quat RootQ0[GROUPS], BoreQ[GROUPS];
// The hand component's transform in the gun component's frame that lays its
// wrist on the gun rig's own (the hand mesh's import basis differs).
var vector HandAlignP[GROUPS];
var quat HandAlignQ[GROUPS];
// Points in the group's effective root frame (root-local, mirrored in Y for
// a left-hand group): world = root position + root rotation * point.
var vector GripE[GROUPS], MuzzleE[GROUPS], BoreE[GROUPS], UpE[GROUPS], HeelE[GROUPS], TargetE[GROUPS];
var vector MagE[GROUPS];
var quat MagQE[GROUPS];
var vector CurP[GROUPS];
var quat CurQ[GROUPS];

// The magazine: hidden on the gun as a prop falls; back before each loop.
var name MagBone[GROUPS];
var byte HasMag[GROUPS], MagHidden[GROUPS];
var StaticMesh MagMesh[GROUPS];
var StaticMeshComponent MagProp;
var int MagGroup;
var float MagReleasedAt;
var vector MagStart, MagDown;
var quat MagQ;

// The .500's cylinder swing: the pivot's opening path from its reload clip,
// and one root-relative control per part on each revolver copy
// ([group * CYL_PARTS + part]).
var VRActionPath CylPath;
var name CylBone[CYL_PARTS];
var SkelControlSingleBone CylControl[36];
var vector CylIdleP[36];
var quat CylIdleQ[36];
var byte CylReady[GROUPS];
var float CylAmount[GROUPS];

// The chest zone's front centre, the body's forward (out of the zone) and
// across to the body's right, read live from VRDualHandInput each frame.
var vector ZoneCentre, ZoneOut, ZoneRight;

var StaticMeshComponent ZoneBar[ZONE_BARS], Spark[SPARKS], Cap;
var Material GlowParent;
var Texture2D White;
var MaterialInstanceConstant ZoneSurface, SparkSurface, CapSurface;
var float CubeHalf, SphereHalf, FlashAt;
var byte Impacted;

// Actors hidden for the show and whether each was hidden before.
var array<Actor> HiddenActors;
var array<byte> HiddenWas;

// ---------------------------------------------------------------- start
function bool Fail(string Why)
{
    `log("KF2VR_KNOCK_TUTORIAL unavailable reason=" $ Why);
    Finish("failed");
    return false;
}

function bool StartShow(VRHandsBridge B, int InMode)
{
    local VRHeldInventory Registry;
    local string Why;
    local int H, Armed;
    Finish("restart");
    if (B == None || B.bDeleteMe || B.HandInventory == None || B.HandInventory.Input == None
        || B.HandInventory.Registry == None) return Fail("no hands");
    if (B.FloatingHandsMesh == None) return Fail("no hand mesh");
    Bridge = B; Input = B.HandInventory.Input; Registry = B.HandInventory.Registry; Mode = InMode;
    StrikeHand = Clamp(Bridge.PreferredWeaponHand, 0, 1);
    Stage = Bridge.Spawn(class'VRKnockTutorialStage', Bridge,, Bridge.Location);
    if (Stage == None) return Fail("stage");
    if (!LoadAssets()) return false;
    PartCount = 0;
    if (Mode == 4)
    {
        Why = BuildGroup(0, class'KFWeap_Pistol_9mm', 0, false);
        if (Why == "") Why = BuildGroup(1, class'KFWeap_Pistol_9mm', 1, false);
        if (Why == "") AddPart(0, 0);
        else { `log("KF2VR_KNOCK_TUTORIAL part=slide unavailable reason=" $ Why); DropGroup(0); DropGroup(1); }
        Why = BuildGroup(2, class'KFWeap_Revolver_SW500', 0, true);
        if (Why == "") Why = BuildGroup(3, class'KFWeap_Revolver_SW500', 1, true);
        if (Why == "") AddPart(1, 2);
        else { `log("KF2VR_KNOCK_TUTORIAL part=muzzle unavailable reason=" $ Why); DropGroup(2); DropGroup(3); }
        if (PartCount == 0) return Fail("no demo guns");
        // Both parts twice (slide, muzzle, slide, muzzle); one part three times.
        Loops = PartCount == 2 ? 4 : 3;
    }
    else
    {
        // The gun hand: the one hand holding a firearm, else the preferred one.
        KnockHand = StrikeHand;
        Armed = 0;
        for (H = 0; H < 2; ++H) if (Input.FirearmHeld(Registry.GetPrimary(H))) Armed = Armed | (1 << H);
        if (Armed == 1) KnockHand = 0;
        else if (Armed == 2) KnockHand = 1;
        Why = BuildGroup(0, class'KFWeap_Pistol_Deagle', KnockHand, false);
        if (Why != "") return Fail(Why);
        AddPart(2, 0);
        if (!UpdateZone()) return Fail("chest zone");
        Loops = 3;
    }
    // Everything is built: only now hide the real hands.
    bActive = true;
    Bridge.KnockTutorial = self;
    StartedAt = Bridge.WorldInfo.RealTimeSeconds;
    LoopIndex = -1; MagReleasedAt = -1; FlashAt = -100; Impacted = 0;
    PrevButtons = Bridge.NativePhysicalButtonMask & 6;
    HoldRealHidden();
    `log("KF2VR_KNOCK_TUTORIAL start mode=" $ Mode @ "parts=" $ PartCount @ "first_kind=" $ PartKind[0]
        @ "loops=" $ Loops @ "strike_hand=" $ StrikeHand @ "knock_hand=" $ KnockHand
        @ "cylinder=" $ (CylReady[2] != 0 && CylReady[3] != 0) @ "hidden_actors=" $ HiddenActors.Length);
    return true;
}

function AddPart(int Kind, int Base)
{
    local int H;
    PartKind[PartCount] = Kind;
    PartBase[PartCount] = Base;
    for (H = 0; H < 2; ++H) if (Base + H < GROUPS && GroupUsed[Base + H] != 0) GroupPart[Base + H] = PartCount;
    ++PartCount;
}

function bool LoadAssets()
{
    local int I;
    GlowParent = Material(DynamicLoadObject("ENV_Sanitarium_MAT.ENV_Sanitarium__Emmisive_Translucent_Decal", class'Material', true));
    White = Texture2D(DynamicLoadObject("EngineResources.WhiteSquareTexture", class'Texture2D', true));
    if (GlowParent == None || White == None || GlowParent.BlendMode != BLEND_Translucent) return Fail("material");
    ZoneSurface = MakeSurface(class'VRInteractionColours'.static.Get(class'VRInteractionColours'.const.ROLE_ACTION), 0.7, 2.0);
    SparkSurface = MakeSurface(MakeColor(255, 222, 130, 255), 0.9, 3.0);
    CapSurface = MakeSurface(class'VRInteractionColours'.static.Get(class'VRInteractionColours'.const.ROLE_ACTION), 0.35, 2.5);
    for (I = 0; I < ZONE_BARS; ++I) ZoneBar[I] = MakeComponent(StaticMesh'EngineMeshes.Cube', ZoneSurface);
    for (I = 0; I < SPARKS; ++I) Spark[I] = MakeComponent(StaticMesh'EngineMeshes.Cube', SparkSurface);
    // The dropped magazine keeps its own mesh's materials.
    MagProp = MakeComponent(StaticMesh'EngineMeshes.Cube', None);
    Cap = MakeComponent(StaticMesh'EngineMeshes.Sphere', CapSurface);
    CubeHalf = MeasureHalf(ZoneBar[0], 128);
    SphereHalf = MeasureHalf(Cap, 50);
    return true;
}

function MaterialInstanceConstant MakeSurface(color Glow, float Opacity, float Intensity)
{
    local MaterialInstanceConstant M;
    local LinearColor L;
    M = new(Stage) class'MaterialInstanceConstant';
    M.SetParent(GlowParent);
    M.SetTextureParameterValue('Texture_D', White);
    L = MakeLinearColor(Glow.R / 255.0, Glow.G / 255.0, Glow.B / 255.0, 1);
    M.SetVectorParameterValue('Vector_Glow_Color', L);
    M.SetScalarParameterValue('Scalar_Glow_Intensity', Intensity);
    M.SetScalarParameterValue('Scalar_Opacity', Opacity);
    return M;
}

function StaticMeshComponent MakeComponent(StaticMesh Mesh, MaterialInterface Surface)
{
    local StaticMeshComponent C;
    C = new(Stage) class'StaticMeshComponent';
    C.SetStaticMesh(Mesh);
    if (Surface != None) C.SetMaterial(0, Surface);
    C.SetActorCollision(false, false);
    C.SetTraceBlocking(false, false);
    C.CastShadow = false;
    C.bCastDynamicShadow = false;
    C.SetHidden(true);
    Stage.AttachComponent(C);
    C.SetAbsolute(true, true, true);
    return C;
}

function float MeasureHalf(StaticMeshComponent C, float Fallback)
{
    local float H;
    C.SetScale(1); C.SetScale3D(vect(1,1,1)); C.SetRotation(rot(0,0,0)); C.SetTranslation(vect(0,0,0));
    C.ForceUpdate(true);
    H = C.Bounds.BoxExtent.X;
    return H >= 1 ? H : Fallback;
}

// ---------------------------------------------------------------- building
// A skinned component on the stage, hidden until placed. A gun keeps the
// skin VRSharedWeaponVisual gave it; a hand takes the real hands' material
// (Surface). The translucent glow is a decal material, which a skinned mesh
// draws as the engine's default checker.
function SetUpSkinned(KFSkeletalMeshComponent C, optional MaterialInterface Surface)
{
    if (Surface != None) C.SetMaterial(0, Surface);
    C.bUseAsOccluder = false;
    C.CastShadow = false;
    C.bCastDynamicShadow = false;
    C.bUpdateSkelWhenNotRendered = true;
    C.SetActorCollision(false, false);
    C.SetTraceBlocking(false, false);
    C.SetBlockRigidBody(false);
    if (Bridge.Arms != None) C.SetLightingChannels(Bridge.Arms.LightingChannels);
    Bridge.UseWorldRendering(C);
    C.SetHidden(true);
    Stage.AttachComponent(C);
    C.SetAbsolute(true, true, true);
}

// One frozen sequence ('VRKnockPose'); a revolver's gun copy also gets one
// root-relative control per cylinder part it has, off until opened.
function AnimTree MakeTree(SkeletalMeshComponent ForMesh, bool bCylinder)
{
    local AnimTree T;
    local AnimNodeSequence Seq;
    local SkelControlSingleBone C;
    local AnimTree.SkelControlListHead Link;
    local int I;
    T = new(Stage) class'AnimTree';
    T.bEnablePooling = false;
    Seq = new(T) class'AnimNodeSequence';
    Seq.NodeName = 'VRKnockPose';
    Seq.bNoNotifies = true;
    T.Children[0].Anim = Seq;
    T.Children[0].Weight = 1;
    if (!bCylinder) return T;
    for (I = 0; I < CYL_PARTS; ++I)
    {
        if (ForMesh.MatchRefBone(CylBone[I]) < 0) continue;
        C = new(T) class'SkelControlSingleBone';
        C.ControlName = name("VRKnockCylinder" $ I);
        C.bApplyTranslation = true;
        C.bAddTranslation = false;
        C.BoneTranslationSpace = BCS_OtherBoneSpace;
        C.TranslationSpaceBoneName = 'RW_Weapon';
        C.bApplyRotation = true;
        C.bAddRotation = false;
        C.BoneRotationSpace = BCS_OtherBoneSpace;
        C.RotationSpaceBoneName = 'RW_Weapon';
        C.bIgnoreWhenNotRendered = false;
        C.bControlledByAnimMetada = false;
        C.bSetStrengthFromAnimNode = false;
        C.bPropagateSetActive = false;
        C.ControlStrength = 0;
        C.StrengthTarget = 0;
        Link.BoneName = CylBone[I];
        Link.ControlHead = C;
        T.SkelControlLists.AddItem(Link);
    }
    return T;
}

// Freezes the component's 'VRKnockPose' on the first frame of Clip.
function bool Freeze(SkeletalMeshComponent C, name Clip)
{
    local AnimNodeSequence Seq;
    Seq = AnimNodeSequence(C.FindAnimNode('VRKnockPose'));
    if (Seq == None) return false;
    Seq.SetAnim(Clip);
    if (Seq.AnimSeq == None) return false;
    Seq.SetPosition(0, false);
    Seq.bPlaying = false;
    return true;
}

// At the origin, unturned, scale 1, pose evaluated: world reads are then the
// component's own frame (asset origin included).
function PlaceIdentity(SkeletalMeshComponent C)
{
    C.SetScale(1); C.SetScale3D(vect(1,1,1));
    C.SetTranslation(vect(0,0,0)); C.SetRotation(rot(0,0,0));
    C.ForceSkelUpdate();
    C.ForceUpdate(false);
}

function vector Eff(int G, vector V)
{
    if (Mirrored[G] != 0) V.Y = -V.Y;
    return V;
}

// Builds group G: class W's stock rig in its own skin and the player's
// hand model posed by the same frozen idle, measured for placement. Returns
// why it could not, or "".
function string BuildGroup(int G, class<KFWeapon> W, int Hand, bool bCylinder)
{
    local KFSkeletalMeshComponent M, HM;
    local vector At, Wrist, HandWrist, Bore, Up, Palm, Near, RestP;
    local quat WristQ, HandWristQ, InvRoot, MagLocalQ, RestQ;
    local rotator Unused;
    local name Socket;
    local int P, Catalog, I;
    P = Bridge.FindProfileByClassName(W.Name);
    if (P < 0 || P >= Bridge.WeaponProfiles.Length) return "profile " $ W.Name;
    GroupUsed[G] = 1; GroupClass[G] = W; GroupHand[G] = Hand; GroupPart[G] = -1;
    Mirrored[G] = byte(Hand == 0); Tidy[G] = 0; PoseChecked[G] = 0;
    RootBone[G] = Bridge.WeaponProfiles[P].RootBone;
    BoreQ[G] = QuatFromRotator(Bridge.WeaponProfiles[P].BoreRotation);
    M = new(Stage) class'KFSkeletalMeshComponent';
    GunMesh[G] = M;
    if (!class'VRSharedWeaponVisual'.static.Configure(M, W, 0) || M.SkeletalMesh == None)
        return "mesh " $ W.default.FirstPersonMeshName;
    SetUpSkinned(M);
    M.SetAnimTreeTemplate(MakeTree(M, bCylinder));
    if (!Freeze(M, Bridge.WeaponProfiles[P].IdleAnimation)) return "idle " $ W.Name;
    PlaceIdentity(M);
    if (M.MatchRefBone(RootBone[G]) < 0) return "root " $ W.Name;
    RootP0[G] = M.GetBoneLocation(RootBone[G]);
    RootQ0[G] = M.GetBoneQuaternion(RootBone[G]);
    InvRoot = QuatInvert(RootQ0[G]);

    HM = new(Stage) class'KFSkeletalMeshComponent';
    HandMesh[G] = HM;
    HM.SetSkeletalMesh(Bridge.FloatingHandsMesh);
    if (HM.SkeletalMesh == None || HM.MatchRefBone('RightHand_1stP') < 0) return "hand mesh";
    HM.AnimSets = M.AnimSets;
    class'VRHandBounds'.static.Apply(HM);
    SetUpSkinned(HM, Bridge.GetFloatingHandsMaterial());
    HM.SetAnimTreeTemplate(MakeTree(HM, false));
    if (!Freeze(HM, Bridge.WeaponProfiles[P].IdleAnimation)) return "hand idle " $ W.Name;
    PlaceIdentity(HM);
    HandWrist = HM.GetBoneLocation('RightHand_1stP');
    HandWristQ = HM.GetBoneQuaternion('RightHand_1stP');
    Wrist = HandWrist; WristQ = HandWristQ;
    if (M.MatchRefBone('RightHand_1stP') >= 0)
    {
        Wrist = M.GetBoneLocation('RightHand_1stP');
        WristQ = M.GetBoneQuaternion('RightHand_1stP');
    }
    HandAlignQ[G] = QuatProduct(WristQ, QuatInvert(HandWristQ));
    HandAlignP[G] = Wrist - QuatRotateVector(HandAlignQ[G], HandWrist);
    GripE[G] = Eff(G, QuatRotateVector(InvRoot, Wrist - RootP0[G]));

    Socket = Bridge.WeaponProfiles[P].MuzzleSocket;
    if (Socket == '' || !M.GetSocketWorldLocationAndRotation(Socket, At, Unused)) return "muzzle " $ W.Name;
    MuzzleE[G] = Eff(G, QuatRotateVector(InvRoot, At - RootP0[G]));
    Bore = Normal(vector(Bridge.WeaponProfiles[P].BoreRotation));
    BoreE[G] = Eff(G, Bore);

    HasMag[G] = 0; MagHidden[G] = 0; MagMesh[G] = None; MagBone[G] = '';
    if (!bCylinder)
    {
        Catalog = class'VRReloadCatalog'.static.FindClass(W);
        MagBone[G] = class'VRReloadCatalog'.static.MagazineBone(Catalog, false);
        if (M.MatchRefBone(MagBone[G]) < 0) return "magazine " $ W.Name;
        At = QuatRotateVector(InvRoot, M.GetBoneLocation(MagBone[G]) - RootP0[G]);
        MagLocalQ = QuatProduct(InvRoot, M.GetBoneQuaternion(MagBone[G]));
        MagE[G] = Eff(G, At);
        MagQE[G] = Mirrored[G] != 0 ? class'VRHandRolePose'.static.MirrorCanonicalRotation(MagLocalQ) : MagLocalQ;
        HasMag[G] = 1;
        MagMesh[G] = StaticMesh(DynamicLoadObject("KF2VRHands.VRAmmo_" $ M.SkeletalMesh.Name, class'StaticMesh', true));
        if (MagMesh[G] == None) `log("KF2VR_KNOCK_TUTORIAL magazine_prop missing=KF2VRHands.VRAmmo_" $ M.SkeletalMesh.Name);
        // Up: from the magazine towards the bore.
        Up = -At;
    }
    else if (M.MatchRefBone('RW_Hammer') >= 0)
        Up = QuatRotateVector(InvRoot, M.GetBoneLocation('RW_Hammer') - RootP0[G]) - QuatRotateVector(InvRoot, At - RootP0[G]);
    else Up = vect(0,0,1);
    Up = Up - Bore * (Up dot Bore);
    if (VSize(Up) < 0.1) Up = vect(0,0,1) - Bore * Bore.Z;
    if (VSize(Up) < 0.01) return "gun frame " $ W.Name;
    UpE[G] = Eff(G, Normal(Up));

    // The real knock's own points (VRDualHandInput.StrikeEject): the heel
    // beside the palm, away from the bore; the knocked gun's slide back on
    // the bore line 2 UU behind the root, or a revolver's muzzle.
    RestPose(G, RestP, RestQ);
    Palm = QuatRotateVector(QuatInvert(RestQ), Bridge.PalmPosition(Hand) - RestP);
    Near = MuzzleE[G] + BoreE[G] * ((Palm - MuzzleE[G]) dot BoreE[G]);
    HeelE[G] = VSize(Palm - Near) > 1 ? Palm + Normal(Palm - Near) * 5 : Palm;
    // A revolver's knock dot (VRDualHandInput.MuzzleDotPoint, the .500's size).
    if (class'VRBreakCatalog'.static.CylinderReloadClass(W))
        TargetE[G] = MuzzleE[G] - BoreE[G] * class'VRDualHandInput'.const.DOT_BACK
            - UpE[G] * (2.0 + class'VRDualHandInput'.const.DOT_DROP);
    else TargetE[G] = MuzzleE[G] - BoreE[G] * ((MuzzleE[G] dot BoreE[G]) + 2);

    CylReady[G] = 0; CylAmount[G] = 0;
    if (bCylinder)
    {
        for (I = 0; I < CYL_PARTS; ++I)
        {
            CylControl[G * CYL_PARTS + I] = None;
            if (M.MatchRefBone(CylBone[I]) < 0) continue;
            CylControl[G * CYL_PARTS + I] = SkelControlSingleBone(M.FindSkelControl(name("VRKnockCylinder" $ I)));
            CylIdleP[G * CYL_PARTS + I] = QuatRotateVector(InvRoot, M.GetBoneLocation(CylBone[I]) - RootP0[G]);
            CylIdleQ[G * CYL_PARTS + I] = QuatProduct(InvRoot, M.GetBoneQuaternion(CylBone[I]));
        }
        if (RootBone[G] == 'RW_Weapon' && CylControl[G * CYL_PARTS] != None && SampleCylinder(M)) CylReady[G] = 1;
        else `log("KF2VR_KNOCK_TUTORIAL cylinder unavailable group=" $ G @ "(the knock shows a jolt and the muzzle dot)");
    }
    return "";
}

// The pivot's opening, sampled once from the revolver's own empty reload on
// a private hidden copy (the same sampler the cylinder reload uses).
function bool SampleCylinder(KFSkeletalMeshComponent M)
{
    local KFSkeletalMeshComponent Ref;
    local AnimTree T;
    local AnimNodeSequence Seq;
    local bool bOk;
    if (CylPath != None) return CylPath.Path.Length > 1;
    CylPath = new(self) class'VRActionPath';
    Ref = new(Stage) class'KFSkeletalMeshComponent';
    Ref.SetSkeletalMesh(M.SkeletalMesh);
    Ref.AnimSets = M.AnimSets;
    Ref.bUpdateSkelWhenNotRendered = true;
    Ref.CastShadow = false;
    Ref.bCastDynamicShadow = false;
    Ref.SetHidden(true);
    T = new(Stage) class'AnimTree';
    Seq = new(T) class'AnimNodeSequence';
    Seq.NodeName = 'VRKnockCylinderRef';
    Seq.bNoNotifies = true;
    T.Children[0].Anim = Seq;
    T.Children[0].Weight = 1;
    Ref.SetAnimTreeTemplate(T);
    CylPath.Ref = Ref;
    CylPath.RefSeq = AnimNodeSequence(Ref.FindAnimNode('VRKnockCylinderRef'));
    CylPath.RefRoot = 'RW_Weapon';
    CylPath.Bones[0] = CylBone[0];
    CylPath.BoneCount = 1;
    if (CylPath.RefSeq == None) { CylPath.Ref = None; return false; }
    Stage.AttachComponent(Ref);
    CylPath.RefSeq.SetAnim(class'KFWeapon'.const.ReloadEmptyMagAnim);
    bOk = CylPath.RefSeq.AnimSeq != None && Ref.MatchRefBone('RW_Weapon') >= 0 && CylPath.Sample('LeftHand_1stP');
    Stage.DetachComponent(Ref);
    CylPath.Ref = None; CylPath.RefSeq = None;
    if (!bOk) CylPath.Path.Length = 0;
    return bOk && CylPath.Path.Length > 1;
}

// ---------------------------------------------------------------- placing
// The controller's fitted aim, as VRHandsBridge.ControllerAimRotation gives
// a firearm.
function quat AimQuat(rotator Raw)
{
    local rotator Fit;
    if (!Bridge.bUseQuest2GripProfile) return QuatFromRotator(Raw);
    Fit.Pitch = int(FClamp(Bridge.FirearmAimPitchDegrees, -80, 80) * 65536.0 / 360.0);
    Fit.Yaw = int(FClamp(Bridge.FirearmAimYawDegrees, -80, 80) * 65536.0 / 360.0);
    Fit.Roll = int(FClamp(Bridge.FirearmAimRollDegrees, -80, 80) * 65536.0 / 360.0);
    return QuatProduct(QuatFromRotator(Raw), QuatFromRotator(Fit));
}

// Where the presenter would hold this gun in this hand now: its root on the
// controller's aim (less the bore turn), its authored wrist on the tracked
// wrist (VRHandsBridge.PlaceWeapon).
function RestPose(int G, out vector P, out quat Q)
{
    local vector At;
    if (GroupHand[G] == 0) { At = Bridge.LeftPosition; Q = AimQuat(Bridge.LeftRotation); }
    else { At = Bridge.RightPosition; Q = AimQuat(Bridge.RightRotation); }
    Q = QuatProduct(Q, QuatInvert(BoreQ[G]));
    P = At - QuatRotateVector(Q, GripE[G]);
}

function SetPose(SkeletalMeshComponent C, vector P, quat Q, vector S)
{
    C.SetScale(1);
    C.SetScale3D(S);
    C.SetTranslation(P);
    C.SetRotation(QuatToRotator(Q));
    C.ForceUpdate(true);
}

// Group G with its gun root at P, turned Q (in the effective root frame).
function PlaceGroup(int G, vector P, quat Q)
{
    local vector S, Pc, Ph;
    local quat Qc, Qh, InvRoot, Align;
    S = Mirrored[G] != 0 ? vect(1,-1,1) : vect(1,1,1);
    InvRoot = QuatInvert(RootQ0[G]);
    Align = HandAlignQ[G];
    if (Mirrored[G] != 0)
    {
        InvRoot = class'VRHandRolePose'.static.MirrorCanonicalRotation(InvRoot);
        Align = class'VRHandRolePose'.static.MirrorCanonicalRotation(Align);
    }
    Qc = QuatProduct(Q, InvRoot);
    Pc = P - QuatRotateVector(Qc, RootP0[G] * S);
    SetPose(GunMesh[G], Pc, Qc, S);
    Qh = QuatProduct(Qc, Align);
    Ph = Pc + QuatRotateVector(Qc, HandAlignP[G] * S);
    SetPose(HandMesh[G], Ph, Qh, S);
    CurP[G] = P; CurQ[G] = Q;
    TidyBones(G);
    if (GunMesh[G].HiddenGame) GunMesh[G].SetHidden(false);
    if (HandMesh[G].HiddenGame) HandMesh[G].SetHidden(false);
    if (PoseChecked[G] == 0)
    {
        PoseChecked[G] = 1;
        `log("KF2VR_KNOCK_TUTORIAL pose group=" $ G @ "weapon=" $ GroupClass[G].Name @ "hand=" $ GroupHand[G]
            @ "mirrored=" $ Mirrored[G] @ "wrist_error=" $ VSize(HandMesh[G].GetBoneLocation('RightHand_1stP')
                - (P + QuatRotateVector(Q, GripE[G])))
            @ "gun_wrist_error=" $ (GunMesh[G].MatchRefBone('RightHand_1stP') >= 0
                ? VSize(GunMesh[G].GetBoneLocation('RightHand_1stP') - (P + QuatRotateVector(Q, GripE[G]))) : -1.0));
    }
}

function HideGroup(int G)
{
    if (GroupUsed[G] == 0) return;
    if (GunMesh[G] != None && !GunMesh[G].HiddenGame) GunMesh[G].SetHidden(true);
    if (HandMesh[G] != None && !HandMesh[G].HiddenGame) HandMesh[G].SetHidden(true);
}

// Bones that must not show, hidden once their pose arrays exist: the gun
// rig's own hand bones and parked spare load, and the ghost hand's other hand.
function TidyBones(int G)
{
    if (Tidy[G] != 0) return;
    class'VRSharedWeaponVisual'.static.HideHands(GunMesh[G], GroupClass[G]);
    HideSpares(G);
    class'VRBoneVisibility'.static.SetVisible(HandMesh[G], 'LeftHand_1stP', false);
    GunMesh[G].ForceSkelUpdate();
    HandMesh[G].ForceSkelUpdate();
    if (class'VRBoneVisibility'.static.IsHidden(HandMesh[G], 'LeftHand_1stP')) Tidy[G] = 1;
}

// VRReloadMeshPresentation's rule: a spare load parked off RW_Weapon (or off
// another spare); the same names under a loaded part are real rounds.
function HideSpares(int G)
{
    local array<name> Spares;
    local name Parent, Kept;
    local int I, Catalog;
    Spares = class'VRReloadMeshPresentation'.default.SpareBoneNames;
    Catalog = class'VRReloadCatalog'.static.FindClass(GroupClass[G]);
    Kept = Catalog >= 0 ? class'VRReloadCatalog'.default.Profiles[Catalog].KeepBone : '';
    for (I = 0; I < Spares.Length; ++I)
    {
        if (GunMesh[G].MatchRefBone(Spares[I]) < 0 || Spares[I] == Kept) continue;
        Parent = GunMesh[G].GetParentBone(Spares[I]);
        if (I < class'VRReloadMeshPresentation'.const.PoppedSpareCount && Parent != 'RW_Weapon'
            && Spares.Find(Parent) < 0) continue;
        class'VRBoneVisibility'.static.SetVisible(GunMesh[G], Spares[I], false);
    }
}

// The cylinder swung out by Amount (0 closed .. 1 fully open): the pivot
// along its sampled path, the cylinder, rounds and extractor turned with it.
function SetCylinder(int G, float Amount)
{
    local vector PP, PivotIdle, Shift;
    local quat PQ, Turn;
    local int I, J;
    if (GroupUsed[G] == 0 || CylReady[G] == 0 || CylPath == None || CylPath.Path.Length < 2) return;
    Amount = FClamp(Amount, 0.0, 1.0);
    if (Abs(Amount - CylAmount[G]) < 0.0005) return;
    CylAmount[G] = Amount;
    if (Amount <= 0.0005)
    {
        for (I = 0; I < CYL_PARTS; ++I)
            if (CylControl[G * CYL_PARTS + I] != None) CylControl[G * CYL_PARTS + I].SetSkelControlStrength(0, 0);
    }
    else
    {
        CylPath.PoseAt(Amount, 0, PP, PQ);
        Turn = QuatProduct(PQ, QuatInvert(CylPath.Path[0].Q[0]));
        Shift = PP - CylPath.Path[0].P[0];
        PivotIdle = CylIdleP[G * CYL_PARTS];
        for (I = 0; I < CYL_PARTS; ++I)
        {
            J = G * CYL_PARTS + I;
            if (CylControl[J] == None) continue;
            CylControl[J].BoneTranslation = PivotIdle + Shift + QuatRotateVector(Turn, CylIdleP[J] - PivotIdle);
            CylControl[J].BoneRotation = QuatToRotator(QuatProduct(Turn, CylIdleQ[J]));
            CylControl[J].SetSkelControlStrength(1, 0);
        }
    }
    GunMesh[G].ForceSkelUpdate();
}

// ---------------------------------------------------------------- the real hands
function HideActor(Actor A)
{
    if (A == None || A.bDeleteMe || A == Stage) return;
    if (HiddenActors.Find(A) < 0)
    {
        HiddenActors.AddItem(A);
        HiddenWas.AddItem(byte(A.bHidden));
    }
    if (!A.bHidden)
    {
        A.SetHidden(true);
        // Now, not at the next component update: the placement that follows
        // would otherwise flush a reattach made while still shown.
        A.ForceUpdateComponents(false, false);
    }
}

// Every actor that draws a real hand or held item: the root bridge, each
// presenting item's presenter, laser and weapon, and the pawn's weapon. Also
// picks up an item presented after the start (a network game keeps running).
// The root bridge calls this right after its render-time placement.
function HoldRealHidden()
{
    local VRHeldInventory Registry;
    local VRWeaponRuntime R;
    local int I;
    if (!bActive || Bridge == None || Bridge.bDeleteMe) return;
    HideActor(Bridge);
    HideActor(Bridge.WeaponLaser);
    if (Bridge.Human != None && Bridge.Human.Weapon != None && !Bridge.Human.Weapon.bHidden)
        HideActor(Bridge.Human.Weapon);
    if (Bridge.HandInventory == None) return;
    Registry = Bridge.HandInventory.Registry;
    if (Registry == None) return;
    for (I = 0; I < Registry.Items.Length; ++I)
    {
        R = Registry.Items[I];
        if (R == None || R.Presenter == None || (R.PrimaryHand < 0 && R.SupportHand < 0)) continue;
        HideActor(R.Presenter);
        HideActor(R.Presenter.WeaponLaser);
        HideActor(R.Item);
    }
}

// A weapon is shown again only while it is still held (its presenter shows
// it again on its next placement anyway); one stowed or dropped meanwhile
// stays hidden as stock and the presenter left it.
function bool StillPresented(KFWeapon W)
{
    local VRHeldInventory Registry;
    local VRWeaponRuntime R;
    if (Bridge == None || Bridge.bDeleteMe || Bridge.HandInventory == None) return false;
    Registry = Bridge.HandInventory.Registry;
    if (Registry == None) return false;
    R = Registry.FindItem(W);
    if (R != None)
        return R.Presenter != None && !R.Presenter.bDeleteMe && (R.PrimaryHand >= 0 || R.SupportHand >= 0);
    return Bridge.Human != None && Bridge.Human.Weapon == W;
}

function RestoreActors()
{
    local Actor A;
    local bool bWas;
    local int I;
    for (I = 0; I < HiddenActors.Length; ++I)
    {
        A = HiddenActors[I];
        if (A == None || A.bDeleteMe) continue;
        bWas = HiddenWas[I] != 0;
        if (KFWeapon(A) != None && !bWas && !StillPresented(KFWeapon(A))) continue;
        if (A.bHidden != bWas)
        {
            A.SetHidden(bWas);
            A.ForceUpdateComponents(false, false);
        }
    }
    HiddenActors.Length = 0;
    HiddenWas.Length = 0;
}

// ---------------------------------------------------------------- running
function bool StillValid()
{
    local int G;
    if (Bridge == None || Bridge.bDeleteMe || Bridge.KnockTutorial != self || Bridge.HandInventory == None
        || Input == None || Bridge.HandInventory.Input != Input || Stage == None || Stage.bDeleteMe) return false;
    for (G = 0; G < GROUPS; ++G)
        if (GroupUsed[G] != 0 && (GunMesh[G] == None || HandMesh[G] == None)) return false;
    return true;
}

// False once it is over: played through, Y / B pressed, or the hands lost.
// The caller then calls Finish.
function bool Advance()
{
    local float Now, Elapsed, T;
    local int Buttons, Pass;
    if (!bActive) return false;
    if (!StillValid()) { `log("KF2VR_KNOCK_TUTORIAL stop reason=hands-changed"); return false; }
    Now = Bridge.WorldInfo.RealTimeSeconds;
    // Y / B: either upper button, newly pressed.
    Buttons = Bridge.NativePhysicalButtonMask & 6;
    if ((Buttons & ~PrevButtons) != 0) { `log("KF2VR_KNOCK_TUTORIAL stop reason=button"); return false; }
    PrevButtons = Buttons;
    Elapsed = Now - StartedAt;
    if (Elapsed >= Loops * CYCLE || Elapsed < 0) return false;
    Pass = int(Elapsed / CYCLE);
    if (Pass != LoopIndex) { LoopIndex = Pass; NewLoop(); }
    T = (Elapsed - Pass * CYCLE) / CYCLE;
    HoldRealHidden();
    if (Mode == 4) PlayGunKnock(T, Now);
    else PlayChestKnock(T, Now);
    UpdateMagazine(Now);
    return true;
}

function NewLoop()
{
    local int G;
    CurrentPart = PartCount > 0 ? LoopIndex % PartCount : 0;
    for (G = 0; G < GROUPS; ++G)
    {
        if (GroupUsed[G] == 0) continue;
        ShowMagazine(G);
        SetCylinder(G, 0);
        if (GroupPart[G] != CurrentPart) HideGroup(G);
    }
    MagReleasedAt = -1; Impacted = 0; FlashAt = -100;
    MagProp.SetHidden(true);
    Cap.SetHidden(true);
    HideSparks();
    HideZone();
}

function float Ease(float A, float B, float T)
{
    local float U;
    U = FClamp((T - A) / (B - A), 0.0, 1.0);
    return U * U * (3.0 - 2.0 * U);
}

// Row 4: the striking grip's heel swings round to the knocked gun, strikes
// (behind the slide, or under a revolver's muzzle from the front), sparks; the
// knocked gun jolts and drops its magazine or swings its cylinder out and
// back; both return to the live hands.
function PlayGunKnock(float T, float Now)
{
    local int GS, GK, Kind;
    local vector PS, PK, K, Dir, Heel0, Approach, Rebound, Heel, Jolt;
    local quat QS, QK;
    local float U;
    Kind = PartKind[CurrentPart];
    GS = PartBase[CurrentPart] + StrikeHand;
    GK = PartBase[CurrentPart] + 1 - StrikeHand;
    RestPose(GS, PS, QS);
    RestPose(GK, PK, QK);
    K = PK + QuatRotateVector(QK, TargetE[GK]);
    Dir = QuatRotateVector(QK, BoreE[GK]);
    if (Kind == 0) Dir = -Dir;
    Heel0 = PS + QuatRotateVector(QS, HeelE[GS]);
    // The dot under a revolver's muzzle is met from in front and below.
    Approach = K + Dir * 10 + vect(0,0,1) * (Kind == 1 ? -3 : 5);
    Rebound = K + Dir * 3 + vect(0,0,1) * (Kind == 1 ? -1 : 2);
    if (T < 0.40)
    {
        U = Ease(0.08, 0.40, T);
        Heel = Heel0 + (Approach - Heel0) * U + vect(0,0,1) * (Sin(U * Pi) * 4);
    }
    else if (T < 0.46)
    {
        U = (T - 0.40) / 0.06; U *= U;
        Heel = Approach + (K - Approach) * U;
    }
    else if (T < 0.62)
    {
        U = Ease(0.46, 0.60, T);
        Heel = K + (Rebound - K) * U;
    }
    else
    {
        U = Ease(0.62, 0.92, T);
        Heel = Rebound + (Heel0 - Rebound) * U + vect(0,0,1) * (Sin(U * Pi) * 4);
    }
    PlaceGroup(GS, PS + (Heel - Heel0), QS);
    if (T >= 0.46 && Impacted == 0)
    {
        Impacted = 1;
        FlashAt = Now;
        if (Kind == 0) ReleaseMagazine(GK, Now);
    }
    // The knocked gun gives way along the blow.
    Jolt = vect(0,0,0);
    if (T >= 0.46 && T < 0.62) Jolt = -Dir * (Sin((T - 0.46) * CYCLE * 60.0) * 0.8 * (1.0 - (T - 0.46) / 0.16));
    PlaceGroup(GK, PK + Jolt, QK);
    if (Kind == 1)
    {
        // Swung out right after the knock, held, flicked shut.
        SetCylinder(GK, Ease(0.47, 0.55, T) - Ease(0.80, 0.88, T));
        PlaceCap(GK, FClamp(1.0 - (Now - FlashAt) / 0.4, 0.0, 1.0), Now);
    }
    PlaceSpark(K, (T >= 0.46 && T < 0.62) ? (T - 0.46) / 0.16 : -1.0);
}

// The knock dot the game draws under a revolver's muzzle while gun knocks
// are on (VRDualHandInput.PlaceMuzzleCap): small, blinking, swelling on the
// knock.
function PlaceCap(int G, float Flash, float Now)
{
    local float Across;
    Across = class'VRDualHandInput'.const.DOT_RADIUS * (1 + 0.8 * Flash);
    CapSurface.SetScalarParameterValue('Scalar_Opacity',
        FClamp(0.25 + 0.6 * (0.5 + 0.5 * Sin(Now * 9.4)) + Flash, 0.0, 1.0));
    Cap.SetTranslation(CurP[G] + QuatRotateVector(CurQ[G], TargetE[G]));
    Cap.SetRotation(rot(0,0,0));
    Cap.SetScale(1);
    Cap.SetScale3D(vect(1,1,1) * (Across / SphereHalf));
    if (Cap.HiddenGame) Cap.SetHidden(false);
    Cap.ForceUpdate(true);
}

// The real chest zone (VRDualHandInput.UpdateChestMarks), now.
function bool UpdateZone()
{
    local quat BodyQ;
    BodyQ = QuatFromRotator(Bridge.BodyYaw());
    ZoneOut = QuatRotateVector(BodyQ, vect(1,0,0));
    ZoneRight = QuatRotateVector(BodyQ, vect(0,1,0));
    ZoneCentre = Input.ChestCentre();
    return Input.ChestArc() >= 1 && Input.ChestHeight() >= 1;
}

// Row 5: the gun comes in front of the chest turned side on, muzzle across
// the body to the other side and a little up, knocks back into the zone,
// holds there, the zone flashes and the magazine drops; then back to the hand.
function PlayChestKnock(float T, float Now)
{
    local vector P0, MidE, Mid0, Mid, PreMid, PressMid, D, ZT;
    local quat Q0, Q, PressQ, From, To;
    local float U;
    if (!UpdateZone()) { HideZone(); return; }
    RestPose(0, P0, Q0);
    MidE = MuzzleE[0] * 0.5;
    Mid0 = P0 + QuatRotateVector(Q0, MidE);
    From = QuatFromRotator(OrthoRotation(BoreE[0], UpE[0] cross BoreE[0], UpE[0]));
    D = Normal(ZoneRight * (KnockHand == 0 ? 0.95 : -0.95) + vect(0,0,1) * 0.3);
    ZT = Normal(vect(0,0,1) - D * D.Z);
    To = QuatFromRotator(OrthoRotation(D, ZT cross D, ZT));
    PressQ = QuatProduct(To, QuatInvert(From));
    PressMid = ZoneCentre + ZoneOut * 2.5;
    PreMid = ZoneCentre + ZoneOut * 16 + vect(0,0,1) * 3;
    Q = Q0;
    if (T < 0.38)
    {
        U = Ease(0.08, 0.38, T);
        Q = QuatSlerp(Q0, PressQ, U, true);
        Mid = Mid0 + (PreMid - Mid0) * U + vect(0,0,1) * (Sin(U * Pi) * 4);
    }
    else if (T < 0.46)
    {
        U = (T - 0.38) / 0.08; U *= U;
        Q = PressQ;
        Mid = PreMid + (PressMid - PreMid) * U;
    }
    else if (T < 0.70)
    {
        Q = PressQ;
        Mid = PressMid - ZoneOut * (0.4 * Ease(0.46, 0.52, T));
    }
    else if (T < 0.78)
    {
        U = Ease(0.70, 0.78, T);
        Q = PressQ;
        Mid = PressMid + (PreMid - PressMid) * U;
    }
    else
    {
        U = Ease(0.78, 0.98, T);
        Q = QuatSlerp(PressQ, Q0, U, true);
        Mid = PreMid + (Mid0 - PreMid) * U + vect(0,0,1) * (Sin(U * Pi) * 4);
    }
    PlaceGroup(0, Mid - QuatRotateVector(Q, MidE), Q);
    // Held about 0.3 s on the chest: the knock.
    if (T >= 0.58 && Impacted == 0)
    {
        Impacted = 1;
        FlashAt = Now;
        ReleaseMagazine(0, Now);
    }
    PlaceZone(FClamp(1.0 - (Now - FlashAt) / 0.35, 0.0, 1.0), T >= 0.38 && T < 0.70);
}

// The zone outline as the game draws it (VRDualHandInput.ChestOutlinePoint),
// brighter, flaring on the knock.
function PlaceZone(float Flash, bool bPressing)
{
    local int I;
    ZoneSurface.SetScalarParameterValue('Scalar_Opacity', (bPressing ? 0.85 : 0.6) + 0.4 * Flash);
    for (I = 0; I < ZONE_BARS; ++I)
        PlaceBar(ZoneBar[I], Input.ChestOutlinePoint(I, 1 + 0.1 * Flash),
            Input.ChestOutlinePoint((I + 1 == ZONE_BARS) ? 0 : I + 1, 1 + 0.1 * Flash), 0.9);
}

function HideZone()
{
    local int I;
    for (I = 0; I < ZONE_BARS; ++I) if (ZoneBar[I] != None && !ZoneBar[I].HiddenGame) ZoneBar[I].SetHidden(true);
}

function PlaceBar(StaticMeshComponent C, vector A, vector B, float Thick)
{
    local vector S;
    S.X = FMax(VSize(B - A), 0.05) / (CubeHalf * 2);
    S.Y = Thick / (CubeHalf * 2);
    S.Z = S.Y;
    C.SetTranslation((A + B) * 0.5);
    C.SetRotation(rotator(B - A));
    C.SetScale(1);
    C.SetScale3D(S);
    if (C.HiddenGame) C.SetHidden(false);
    C.ForceUpdate(true);
}

function HideSparks()
{
    local int I;
    for (I = 0; I < SPARKS; ++I) if (Spark[I] != None) Spark[I].SetHidden(true);
}

// Short rays round the knock in the plane facing the eyes (particles do not
// play while paused); Phase runs 0..1.
function PlaceSpark(vector Centre, float Phase)
{
    local vector View, Right, Up, Dir;
    local float A, R1, R2;
    local int I;
    if (Phase < 0 || Phase > 1) { HideSparks(); return; }
    View = Normal(Centre - Bridge.HeadPosition);
    Right = View cross vect(0,0,1);
    Right = VSize(Right) < 0.1 ? vect(0,1,0) : Normal(Right);
    Up = Normal(Right cross View);
    SparkSurface.SetScalarParameterValue('Scalar_Opacity', 0.95 * (1 - Phase * Phase));
    for (I = 0; I < SPARKS; ++I)
    {
        A = I * Pi / 3.0 + 0.3;
        Dir = Right * Cos(A) + Up * Sin(A);
        R1 = 0.5 + 3.5 * Phase;
        R2 = R1 + 2.5 * (1 - Phase) + 0.6;
        PlaceBar(Spark[I], Centre + Dir * R1, Centre + Dir * R2, 0.3);
    }
}

// ---------------------------------------------------------------- magazine
function ReleaseMagazine(int G, float Now)
{
    if (GroupUsed[G] == 0 || HasMag[G] == 0 || MagReleasedAt >= 0) return;
    MagGroup = G;
    MagStart = CurP[G] + QuatRotateVector(CurQ[G], MagE[G]);
    MagQ = QuatProduct(CurQ[G], MagQE[G]);
    // Out of the grip, away from the bore.
    MagDown = -QuatRotateVector(CurQ[G], UpE[G]);
    MagReleasedAt = Now;
    if (class'VRBoneVisibility'.static.SetVisible(GunMesh[G], MagBone[G], false)) MagHidden[G] = 1;
    GunMesh[G].ForceSkelUpdate();
    if (MagMesh[G] != None) MagProp.SetStaticMesh(MagMesh[G]);
}

function ShowMagazine(int G)
{
    if (MagHidden[G] == 0) return;
    MagHidden[G] = 0;
    if (GunMesh[G] == None) return;
    class'VRBoneVisibility'.static.SetVisible(GunMesh[G], MagBone[G], true);
    GunMesh[G].ForceSkelUpdate();
}

// The prop slides out of the grip, falls, turns and fades.
function UpdateMagazine(float Now)
{
    local float D;
    local rotator R;
    if (MagProp == None) return;
    if (MagReleasedAt < 0 || MagMesh[MagGroup] == None) { if (!MagProp.HiddenGame) MagProp.SetHidden(true); return; }
    D = Now - MagReleasedAt;
    if (D > 0.9) { if (!MagProp.HiddenGame) MagProp.SetHidden(true); return; }
    R = QuatToRotator(MagQ);
    R.Roll += int(D * 9000);
    MagProp.SetTranslation(MagStart + MagDown * (4.5 * FMin(1, D / 0.1))
        - vect(0,0,1) * (0.5 * 300.0 * Square(FMax(0, D - 0.1))));
    MagProp.SetRotation(R);
    MagProp.SetScale(1);
    MagProp.SetScale3D(Mirrored[MagGroup] != 0 ? vect(1,-1,1) : vect(1,1,1));
    if (MagProp.HiddenGame) MagProp.SetHidden(false);
    MagProp.ForceUpdate(true);
}

// ---------------------------------------------------------------- finish
function DropComponent(ActorComponent C)
{
    if (C != None && Stage != None && !Stage.bDeleteMe) Stage.DetachComponent(C);
}

function DropGroup(int G)
{
    local int I;
    DropComponent(GunMesh[G]);
    DropComponent(HandMesh[G]);
    GunMesh[G] = None; HandMesh[G] = None;
    GroupUsed[G] = 0; GroupPart[G] = -1; GroupClass[G] = None;
    HasMag[G] = 0; MagHidden[G] = 0; MagMesh[G] = None; MagBone[G] = '';
    CylReady[G] = 0; CylAmount[G] = 0;
    for (I = 0; I < CYL_PARTS; ++I) CylControl[G * CYL_PARTS + I] = None;
}

// Puts back exactly what StartShow changed and drops every ghost. Safe to
// call at any point, any number of times.
function Finish(string Why)
{
    local int G, I;
    if (bActive) `log("KF2VR_KNOCK_TUTORIAL end reason=" $ Why);
    // Off first: the presenters and HUD show the real hands again from their
    // next placement.
    bActive = false;
    RestoreActors();
    if (Bridge != None && Bridge.KnockTutorial == self) Bridge.KnockTutorial = None;
    for (G = 0; G < GROUPS; ++G) DropGroup(G);
    for (I = 0; I < ZONE_BARS; ++I) { DropComponent(ZoneBar[I]); ZoneBar[I] = None; }
    for (I = 0; I < SPARKS; ++I) { DropComponent(Spark[I]); Spark[I] = None; }
    DropComponent(MagProp); MagProp = None;
    DropComponent(Cap); Cap = None;
    if (Stage != None && !Stage.bDeleteMe) Stage.Destroy();
    Stage = None;
    CylPath = None;
    ZoneSurface = None; SparkSurface = None; CapSurface = None;
    PartCount = 0; MagReleasedAt = -1;
    Bridge = None; Input = None;
}

defaultproperties
{
    MagReleasedAt=-1
    CylBone(0)=RW_Cylinder_Pivot
    CylBone(1)=RW_Cylinder
    CylBone(2)=RW_Bullets1
    CylBone(3)=RW_Bullets2
    CylBone(4)=RW_Bullets3
    CylBone(5)=RW_Bullets4
    CylBone(6)=RW_Bullets5
    CylBone(7)=RW_ExtractorPin
    CylBone(8)=RW_ExtractorHead
}
