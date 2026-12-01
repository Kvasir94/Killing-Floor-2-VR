// Holds the knock tutorial's ghost hands, guns and marks (VRKnockTutorial).
// Its own local actor, so hiding the real hands' actors (the hands bridge,
// presenters and weapons) for the show leaves the ghosts drawn.
class VRKnockTutorialStage extends Actor
    notplaceable
    transient;

defaultproperties
{
    RemoteRole=ROLE_None
    bHidden=false
    bCollideActors=false
    bBlockActors=false
    bCollideWorld=false
    bProjTarget=false
}
