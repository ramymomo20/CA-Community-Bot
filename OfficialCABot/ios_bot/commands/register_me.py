from ios_bot.config import *

from ios_bot.db.players import _normalize_legacy_steam_id


@bot.slash_command(
    name="player_register",
    description="Link your Steam ID to your Discord account.",
)
async def register_me(
    ctx: ApplicationContext,
    steam_id: Option(str, "STEAM_0:X:Y, [U:1:X] or your 17-digit SteamID64"),
):
    await ctx.defer(ephemeral=True)

    sid = _normalize_legacy_steam_id(steam_id)
    if not sid:
        await ctx.followup.send("❌ That doesn't look like a Steam ID.", ephemeral=True)
        return

    try:
        mine = await bot.db.players.get_player_by_discord_id(ctx.user.id)
        owner = await bot.db.players.get_player_by_steam_id(sid)
        # Changing an existing ID would orphan match history, so that stays admin-only.
        if mine and mine.get("steam_id") and mine["steam_id"] != sid:
            message = f"❌ You're already linked to `{mine['steam_id']}`. Ask an admin to use /link_alt_steam."
        elif owner and owner["steam_id"] != sid:
            message = "❌ That Steam ID is already linked to another player. Ask an admin."
        elif await bot.db.players.register_player(ctx.user.id, ctx.user.display_name, sid):
            message = f"✅ Linked `{sid}` to your Discord account."
        else:
            message = "❌ Couldn't link that Steam ID (it may belong to someone else). Ask an admin."
    except Exception as e:
        message = f"Registration failed: {e}"

    await ctx.followup.send(message, ephemeral=True)


@bot.slash_command(
    name="link_alt_steam",
    description="Admin: link a secondary Steam ID to an existing player account.",
)
@commands.has_permissions(administrator=True)
async def link_alt_steam(
    ctx: ApplicationContext,
    secondary_steam_id: Option(str, "Secondary Steam ID to link"),
    player: Option(discord.Member, "Target player by Discord account", required=False, default=None),
    primary_steam_id: Option(str, "Target primary Steam ID (if not using Discord user)", required=False, default=None),
):
    await ctx.defer(ephemeral=True)

    if not player and not primary_steam_id:
        await ctx.followup.send(
            "Provide either a Discord user or a primary Steam ID.",
            ephemeral=True,
        )
        return

    try:
        ok, message = await bot.db.players.link_secondary_steam_id(
            secondary_steam_id=str(secondary_steam_id or "").strip(),
            primary_steam_id=str(primary_steam_id).strip() if primary_steam_id else None,
            discord_id=player.id if player else None,
        )
    except Exception as e:
        await ctx.followup.send(f"Failed to link Steam ID: {e}", ephemeral=True)
        return

    await ctx.followup.send(
        f"{'✅' if ok else '❌'} {message}",
        ephemeral=True,
    )
