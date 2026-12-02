"""Game install and UModel locations shared by the asset generators.

tools/build-from-source.ps1 sets KF2VR_GAME_ROOT from its -GameRoot argument,
so generators work for any install path. Without it they fall back to the
development PC's Steam library.
"""
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_GAME_ROOT = Path('D:/SteamLibrary/steamapps/common/killingfloor2')


def game_root():
    value = os.environ.get('KF2VR_GAME_ROOT')
    return Path(value) if value else DEFAULT_GAME_ROOT


def umodel():
    """The pinned UModel that tools/prepare_art_dependencies.py downloads."""
    value = os.environ.get('KF2VR_UMODEL')
    return Path(value) if value else ROOT / 'build/art-dependencies/umodel.exe'
