"""/player_register must never move a Steam ID between people."""
import asyncio
import sys
import types
from unittest.mock import AsyncMock, MagicMock

import pytest

from conftest import load_module_from_file

MINE = "STEAM_0:1:111"
OTHER = "STEAM_0:0:222"


def _register(monkeypatch, steam_id, mine=None, owner=None):
    bot = MagicMock()
    bot.slash_command = lambda **_: lambda f: f
    bot.db.players.get_player_by_discord_id = AsyncMock(return_value=mine)
    bot.db.players.get_player_by_steam_id = AsyncMock(return_value=owner)
    bot.db.players.register_player = AsyncMock(return_value=True)

    config = types.ModuleType("ios_bot.config")
    config.bot = bot
    config.ApplicationContext = config.discord = MagicMock()
    config.Option = lambda *a, **k: None
    config.commands = MagicMock()
    config.commands.has_permissions = lambda **_: lambda f: f
    players = types.ModuleType("ios_bot.db.players")
    players._normalize_legacy_steam_id = lambda v: v if v.startswith("STEAM_0:") else None
    for name, module in {
        "ios_bot": types.ModuleType("ios_bot"),
        "ios_bot.config": config,
        "ios_bot.db": types.ModuleType("ios_bot.db"),
        "ios_bot.db.players": players,
    }.items():
        monkeypatch.setitem(sys.modules, name, module)

    command = load_module_from_file("ios_bot/commands/register_me.py").register_me
    ctx = MagicMock()
    ctx.defer = ctx.followup.send = AsyncMock()
    asyncio.run(command(ctx, steam_id))
    return bot.db.players.register_player


@pytest.mark.parametrize(
    "steam_id, mine, owner",
    [
        ("garbage", None, None),
        (OTHER, {"steam_id": MINE}, None),  # changing your own ID is admin-only
        (OTHER, None, {"steam_id": MINE}),  # someone else's alt account
    ],
)
def test_refused(monkeypatch, steam_id, mine, owner):
    _register(monkeypatch, steam_id, mine, owner).assert_not_awaited()


@pytest.mark.parametrize(
    "mine, owner",
    [(None, None), (None, {"steam_id": MINE}), ({"steam_id": MINE}, {"steam_id": MINE})],
)
def test_allowed(monkeypatch, mine, owner):
    _register(monkeypatch, MINE, mine, owner).assert_awaited_once()
