-- Fresh-install schema for the bot: an EMPTY database (new Supabase project).
-- Run once, in the Supabase SQL editor or with psql. It runs in one transaction
-- and fails without changing anything if the tables already exist.
-- Not an upgrade script: never point it at a database that holds data.

BEGIN;
SET LOCAL search_path = public;

-- ===== Functions =====
CREATE OR REPLACE FUNCTION public.normalize_team_name(v text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT regexp_replace(lower(trim(coalesce(v, ''))), '[^a-z0-9]+', '', 'g');
$function$;

CREATE OR REPLACE FUNCTION public.get_default_main_guild_id()
 RETURNS bigint
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_main_guild_id BIGINT;
BEGIN
    BEGIN
        EXECUTE 'SELECT guild_id FROM MAIN_DISCORD ORDER BY id ASC LIMIT 1'
        INTO v_main_guild_id;
    EXCEPTION
        WHEN undefined_table THEN
            v_main_guild_id := 0;
    END;

    RETURN COALESCE(v_main_guild_id, 0);
END;
$function$;

CREATE OR REPLACE FUNCTION public.set_updated_at()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_updated_at_column()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.apply_match_team_alias_mapping()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_home_gid bigint;
  v_away_gid bigint;
BEGIN
  -- Home side: only map if currently NULL
  IF NEW.home_guild_id IS NULL AND NEW.home_team_name IS NOT NULL THEN
    SELECT a.guild_id
      INTO v_home_gid
      FROM public.team_name_aliases a
     WHERE a.alias_norm = public.normalize_team_name(NEW.home_team_name)
     LIMIT 1;

    IF v_home_gid IS NOT NULL THEN
      NEW.home_guild_id := v_home_gid;
    END IF;
  END IF;

  -- Away side: only map if currently NULL
  IF NEW.away_guild_id IS NULL AND NEW.away_team_name IS NOT NULL THEN
    SELECT a.guild_id
      INTO v_away_gid
      FROM public.team_name_aliases a
     WHERE a.alias_norm = public.normalize_team_name(NEW.away_team_name)
     LIMIT 1;

    IF v_away_gid IS NOT NULL THEN
      NEW.away_guild_id := v_away_gid;
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

-- ===== Tables =====
CREATE TABLE main_discord (
    id serial,
    guild_id bigint NOT NULL,
    guild_name character varying(255) NOT NULL,
    sixes_channels jsonb DEFAULT '[]'::jsonb,
    eights_channels jsonb DEFAULT '[]'::jsonb,
    results_channel bigint,
    admin_role_id bigint,
    team_leader_role_id bigint,
    created_at timestamp without time zone DEFAULT now(),
    updated_at timestamp without time zone DEFAULT now(),
    fixtures_channel jsonb DEFAULT '[]'::jsonb,
    fives_channels jsonb DEFAULT '[]'::jsonb,
    confirmed_channel jsonb,
    captains_channel jsonb
);

CREATE TABLE ios_servers (
    id serial,
    name character varying(255) NOT NULL,
    address character varying(255) NOT NULL,
    password text NOT NULL,
    sftp_ip character varying(255),
    host_username character varying(255),
    host_password text,
    server_type character varying(50) DEFAULT 'linux'::character varying,
    is_active boolean DEFAULT true,
    created_at timestamp without time zone DEFAULT now(),
    updated_at timestamp without time zone DEFAULT now(),
    in_game_server_name character varying(255)
);

CREATE TABLE server_assets (
    id serial,
    guild_id bigint DEFAULT get_default_main_guild_id() NOT NULL,
    asset_type character varying(20) NOT NULL,
    asset_key character varying(100) NOT NULL,
    discord_id character varying(255) NOT NULL,
    asset_name character varying(255),
    raw_value character varying(255),
    created_by bigint,
    created_at timestamp without time zone DEFAULT now(),
    updated_at timestamp without time zone DEFAULT now()
);

CREATE TABLE iosca_players (
    steam_id character varying(255) NOT NULL,
    discord_id character varying,
    discord_name character varying(255) NOT NULL,
    rating numeric(4,2) DEFAULT 5.0,
    rating_updated_at timestamp without time zone DEFAULT now(),
    registered_at timestamp without time zone DEFAULT now(),
    last_active timestamp without time zone DEFAULT now(),
    updated_at timestamp without time zone DEFAULT now(),
    linked_steam_ids jsonb DEFAULT '[]'::jsonb NOT NULL,
    total_appearances integer DEFAULT 0 NOT NULL,
    total_minutes integer DEFAULT 0 NOT NULL,
    atk_rating numeric(4,2),
    mid_rating numeric(4,2),
    def_rating numeric(4,2),
    gk_rating numeric(4,2),
    atk_appearances integer DEFAULT 0 NOT NULL,
    mid_appearances integer DEFAULT 0 NOT NULL,
    def_appearances integer DEFAULT 0 NOT NULL,
    gk_appearances integer DEFAULT 0 NOT NULL,
    atk_minutes integer DEFAULT 0 NOT NULL,
    mid_minutes integer DEFAULT 0 NOT NULL,
    def_minutes integer DEFAULT 0 NOT NULL,
    gk_minutes integer DEFAULT 0 NOT NULL,
    main_role character varying(3),
    main_role_rating numeric(4,2),
    display_main_role_rating numeric(4,2),
    last_match_at timestamp without time zone,
    preferred_main_role character varying(8),
    preferred_position character varying(8),
    player_tier character varying(10)
);

CREATE TABLE iosca_teams (
    guild_id bigint NOT NULL,
    guild_name character varying(255) NOT NULL,
    guild_icon text,
    captain_id bigint NOT NULL,
    captain_name character varying(255) NOT NULL,
    players jsonb DEFAULT '[]'::jsonb,
    eights_channels jsonb DEFAULT '[]'::jsonb,
    sixes_channels jsonb DEFAULT '[]'::jsonb,
    is_national_team boolean DEFAULT false,
    is_mix_team boolean DEFAULT false,
    average_rating numeric(4,2) DEFAULT 5.0,
    created_at timestamp without time zone DEFAULT now(),
    updated_at timestamp without time zone DEFAULT now(),
    fives_channels jsonb DEFAULT '[]'::jsonb,
    press_channel_id bigint,
    vice_captain_ids jsonb DEFAULT '[]'::jsonb NOT NULL,
    is_active boolean DEFAULT true NOT NULL
);

CREATE TABLE team_name_aliases (
    id bigserial,
    alias_name text NOT NULL,
    alias_norm text GENERATED ALWAYS AS (normalize_team_name(alias_name)) STORED,
    guild_id bigint NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);

CREATE TABLE team_lineups (
    guild_id bigint NOT NULL,
    channel_id bigint NOT NULL,
    context_type character varying(32),
    lineup jsonb DEFAULT '{}'::jsonb NOT NULL,
    updated_at timestamp without time zone DEFAULT now()
);

CREATE TABLE challenge_state (
    challenge_id text NOT NULL,
    payload jsonb NOT NULL,
    updated_at timestamp without time zone DEFAULT now()
);

CREATE TABLE match_stats (
    id serial,
    match_id character varying(255) NOT NULL,
    datetime timestamp without time zone NOT NULL,
    home_guild_id bigint,
    away_guild_id bigint,
    home_score integer DEFAULT 0 NOT NULL,
    away_score integer DEFAULT 0 NOT NULL,
    game_type character varying(10) NOT NULL,
    home_lineup jsonb DEFAULT '[]'::jsonb,
    away_lineup jsonb DEFAULT '[]'::jsonb,
    substitutions jsonb DEFAULT '[]'::jsonb,
    extratime boolean DEFAULT false,
    penalties boolean DEFAULT false,
    created_at timestamp without time zone DEFAULT now(),
    updated_at timestamp without time zone DEFAULT now(),
    home_team_name character varying(255),
    away_team_name character varying(255),
    source_filename text,
    match_summary_home jsonb DEFAULT '[]'::jsonb NOT NULL,
    match_summary_away jsonb DEFAULT '[]'::jsonb NOT NULL,
    comeback_flag boolean DEFAULT false NOT NULL
);

CREATE TABLE player_match_data (
    id serial,
    match_id character varying(255) NOT NULL,
    steam_id character varying(255) NOT NULL,
    guild_id bigint,
    position character varying(10),
    goals integer DEFAULT 0,
    assists integer DEFAULT 0,
    second_assists integer DEFAULT 0,
    shots integer DEFAULT 0,
    shots_on_goal integer DEFAULT 0,
    passes_completed integer DEFAULT 0,
    passes_attempted integer DEFAULT 0,
    chances_created integer DEFAULT 0,
    key_passes integer DEFAULT 0,
    interceptions integer DEFAULT 0,
    tackles integer DEFAULT 0,
    sliding_tackles_completed integer DEFAULT 0,
    fouls integer DEFAULT 0,
    yellow_cards integer DEFAULT 0,
    red_cards integer DEFAULT 0,
    keeper_saves integer DEFAULT 0,
    keeper_saves_caught integer DEFAULT 0,
    goals_conceded integer DEFAULT 0,
    offsides integer DEFAULT 0,
    own_goals integer DEFAULT 0,
    time_played integer DEFAULT 0,
    time_gk integer DEFAULT 0,
    time_def integer DEFAULT 0,
    time_mid integer DEFAULT 0,
    time_att integer DEFAULT 0,
    distance_covered numeric(10,2) DEFAULT 0,
    pass_accuracy numeric(5,2) DEFAULT 0,
    created_at timestamp without time zone DEFAULT now(),
    updated_at timestamp without time zone DEFAULT now(),
    fouls_suffered integer DEFAULT 0,
    free_kicks integer DEFAULT 0,
    penalties integer DEFAULT 0,
    corners integer DEFAULT 0,
    throw_ins integer DEFAULT 0,
    goal_kicks integer DEFAULT 0,
    possession numeric(5,2) DEFAULT 0,
    event_timestamps jsonb DEFAULT '{}'::jsonb NOT NULL,
    player_name character varying,
    status character varying(32),
    clutch_actions jsonb DEFAULT '[]'::jsonb NOT NULL,
    sub_impact jsonb DEFAULT '{}'::jsonb NOT NULL,
    guild_team_name character varying(255),
    match_rating numeric(4,2),
    is_match_mvp boolean DEFAULT false NOT NULL,
    mvp_score numeric(4,2),
    mvp_key_stats jsonb DEFAULT '[]'::jsonb NOT NULL,
    is_single_keeper boolean DEFAULT false NOT NULL,
    opponent_conceded integer DEFAULT 0 NOT NULL
);

CREATE TABLE match_events (
    id bigserial,
    match_stats_id integer NOT NULL,
    match_id character varying(255) NOT NULL,
    event_index integer NOT NULL,
    event_type character varying(32) NOT NULL,
    raw_event character varying(64),
    team character varying(16),
    period character varying(64),
    raw_second integer,
    match_second integer,
    minute integer,
    clock character varying(16),
    player1_steam_id character varying(255),
    player2_steam_id character varying(255),
    player3_steam_id character varying(255),
    body_part integer,
    x double precision,
    y double precision,
    norm_x double precision,
    norm_y double precision,
    field_min_x double precision,
    field_min_y double precision,
    field_max_x double precision,
    field_max_y double precision,
    raw_event_payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp without time zone DEFAULT now()
);

CREATE TABLE match_import_skips (
    match_id text NOT NULL,
    filename text,
    reason text,
    match_datetime timestamp without time zone,
    skipped_at timestamp without time zone DEFAULT now()
);

CREATE TABLE match_stats_exclusions (
    match_stats_id integer NOT NULL,
    exclude_from_stats boolean DEFAULT true NOT NULL,
    reason text,
    updated_by_discord_id bigint,
    created_at timestamp without time zone DEFAULT now() NOT NULL,
    updated_at timestamp without time zone DEFAULT now() NOT NULL
);

CREATE TABLE player_match_stat_exclusions (
    match_stats_id integer NOT NULL,
    steam_id character varying(255) NOT NULL,
    exclude_from_stats boolean DEFAULT true NOT NULL,
    reason text,
    updated_by_discord_id bigint,
    created_at timestamp without time zone DEFAULT now() NOT NULL,
    updated_at timestamp without time zone DEFAULT now() NOT NULL
);

CREATE TABLE player_rating_history (
    id bigserial,
    steam_id character varying(255) NOT NULL,
    player_name character varying(255),
    rating numeric(4,2),
    atk_rating numeric(4,2),
    mid_rating numeric(4,2),
    def_rating numeric(4,2),
    gk_rating numeric(4,2),
    main_role character varying(16),
    main_role_rating numeric(4,2),
    display_main_role_rating numeric(4,2),
    total_appearances integer,
    total_minutes integer,
    last_match_at timestamp without time zone,
    formula_version character varying(64) DEFAULT 'role_based_v1'::character varying NOT NULL,
    source character varying(64) DEFAULT 'ratings_rebuild'::character varying NOT NULL,
    rating_run_at timestamp without time zone DEFAULT now() NOT NULL,
    created_at timestamp without time zone DEFAULT now() NOT NULL
);

CREATE TABLE tournaments (
    id serial,
    name character varying(255) NOT NULL,
    format character varying(10) NOT NULL,
    status character varying(20) DEFAULT 'active'::character varying NOT NULL,
    num_teams integer NOT NULL,
    points_win integer DEFAULT 3 NOT NULL,
    points_draw integer DEFAULT 1 NOT NULL,
    points_loss integer DEFAULT 0 NOT NULL,
    created_by bigint,
    created_at timestamp without time zone DEFAULT now(),
    updated_at timestamp without time zone DEFAULT now(),
    league_count integer DEFAULT 1 NOT NULL,
    auto_sync_require_confirmed_schedule boolean
);

CREATE TABLE tournament_teams (
    id serial,
    tournament_id integer NOT NULL,
    guild_id bigint,
    team_name_snapshot character varying(255) NOT NULL,
    team_icon_snapshot character varying(255),
    seed integer,
    league_key character varying(1) DEFAULT 'A'::character varying NOT NULL
);

CREATE TABLE tournament_fixtures (
    id serial,
    tournament_id integer NOT NULL,
    week_number integer,
    week_label text,
    home_guild_id bigint,
    away_guild_id bigint,
    home_name_raw text,
    away_name_raw text,
    created_at timestamp without time zone DEFAULT now(),
    is_active boolean DEFAULT true NOT NULL,
    is_played boolean DEFAULT false NOT NULL,
    played_match_stats_id integer,
    played_at timestamp without time zone,
    is_draw_home boolean DEFAULT false NOT NULL,
    is_draw_away boolean DEFAULT false NOT NULL,
    is_forfeit_home boolean DEFAULT false NOT NULL,
    is_forfeit_away boolean DEFAULT false NOT NULL,
    forfeit_score integer DEFAULT 7 NOT NULL,
    result_set_by bigint,
    result_set_at timestamp without time zone,
    league_key character varying(1) DEFAULT 'A'::character varying NOT NULL,
    stage_type character varying(32) DEFAULT 'league'::character varying NOT NULL,
    round_number integer,
    bracket_slot integer,
    home_source text,
    away_source text,
    winner_guild_id bigint,
    winner_to_fixture_id integer,
    loser_to_fixture_id integer
);

CREATE TABLE tournament_schedules (
    id serial,
    tournament_id integer NOT NULL,
    fixture_id integer NOT NULL,
    proposed_by bigint,
    proposed_time timestamp without time zone NOT NULL,
    slot_start timestamp without time zone NOT NULL,
    server_name text,
    status text DEFAULT 'pending'::text NOT NULL,
    last_action_by bigint,
    confirmed_at timestamp without time zone,
    reminder_sent_at timestamp without time zone,
    created_at timestamp without time zone DEFAULT now(),
    updated_at timestamp without time zone DEFAULT now(),
    proposal_expires_at timestamp without time zone,
    proposal_message_ids jsonb DEFAULT '{}'::jsonb
);

CREATE TABLE active_match_contexts (
    id bigserial,
    primary_channel_id bigint NOT NULL,
    secondary_channel_id bigint,
    team1_name character varying(255) NOT NULL,
    team2_name character varying(255) NOT NULL,
    team1_name_norm text NOT NULL,
    team2_name_norm text NOT NULL,
    team1_guild_id bigint,
    team2_guild_id bigint,
    game_type character varying(10),
    source_kind character varying(32) DEFAULT 'standard'::character varying NOT NULL,
    match_stats_id integer,
    created_at timestamp without time zone DEFAULT now(),
    finished_at timestamp without time zone,
    tournament_id integer,
    fixture_id integer,
    schedule_id integer,
    game_server_id integer
);

-- ===== Primary keys, unique and check constraints =====
ALTER TABLE active_match_contexts ADD CONSTRAINT active_match_contexts_pkey PRIMARY KEY (id);
ALTER TABLE challenge_state ADD CONSTRAINT challenge_state_pkey PRIMARY KEY (challenge_id);
ALTER TABLE ios_servers ADD CONSTRAINT ios_servers_name_key UNIQUE (name);
ALTER TABLE ios_servers ADD CONSTRAINT ios_servers_pkey PRIMARY KEY (id);
ALTER TABLE iosca_players ADD CONSTRAINT iosca_players_linked_steam_ids_is_array CHECK ((jsonb_typeof(linked_steam_ids) = 'array'::text));
ALTER TABLE iosca_players ADD CONSTRAINT iosca_players_main_role_check CHECK (((main_role IS NULL) OR ((main_role)::text = ANY ((ARRAY['ATK'::character varying, 'MID'::character varying, 'DEF'::character varying, 'GK'::character varying])::text[]))));
ALTER TABLE iosca_players ADD CONSTRAINT iosca_players_pkey PRIMARY KEY (steam_id);
ALTER TABLE iosca_players ADD CONSTRAINT iosca_players_player_tier_check CHECK (((player_tier IS NULL) OR ((player_tier)::text = ANY ((ARRAY['premier'::character varying, 'pro'::character varying])::text[]))));
ALTER TABLE iosca_teams ADD CONSTRAINT iosca_teams_pkey PRIMARY KEY (guild_id);
ALTER TABLE iosca_teams ADD CONSTRAINT iosca_teams_vice_captain_ids_is_array CHECK ((jsonb_typeof(vice_captain_ids) = 'array'::text));
ALTER TABLE main_discord ADD CONSTRAINT main_discord_guild_id_key UNIQUE (guild_id);
ALTER TABLE main_discord ADD CONSTRAINT main_discord_pkey PRIMARY KEY (id);
ALTER TABLE match_events ADD CONSTRAINT match_events_match_stats_id_event_index_key UNIQUE (match_stats_id, event_index);
ALTER TABLE match_events ADD CONSTRAINT match_events_pkey PRIMARY KEY (id);
ALTER TABLE match_import_skips ADD CONSTRAINT match_import_skips_pkey PRIMARY KEY (match_id);
ALTER TABLE match_stats ADD CONSTRAINT match_stats_game_type_check CHECK (((game_type)::text = ANY ((ARRAY['5v5'::character varying, '6v6'::character varying, '8v8'::character varying])::text[])));
ALTER TABLE match_stats ADD CONSTRAINT match_stats_match_id_key UNIQUE (match_id);
ALTER TABLE match_stats ADD CONSTRAINT match_stats_pkey PRIMARY KEY (id);
ALTER TABLE match_stats_exclusions ADD CONSTRAINT match_stats_exclusions_pkey PRIMARY KEY (match_stats_id);
ALTER TABLE player_match_data ADD CONSTRAINT player_match_data_pkey PRIMARY KEY (id);
ALTER TABLE player_match_stat_exclusions ADD CONSTRAINT player_match_stat_exclusions_pkey PRIMARY KEY (match_stats_id, steam_id);
ALTER TABLE player_rating_history ADD CONSTRAINT player_rating_history_pkey PRIMARY KEY (id);
ALTER TABLE server_assets ADD CONSTRAINT server_assets_asset_type_check CHECK (((asset_type)::text = ANY ((ARRAY['role'::character varying, 'emoji'::character varying])::text[])));
ALTER TABLE server_assets ADD CONSTRAINT server_assets_guild_id_asset_type_asset_key_key UNIQUE (guild_id, asset_type, asset_key);
ALTER TABLE server_assets ADD CONSTRAINT server_assets_pkey PRIMARY KEY (id);
ALTER TABLE team_lineups ADD CONSTRAINT team_lineups_pkey PRIMARY KEY (guild_id, channel_id);
ALTER TABLE team_name_aliases ADD CONSTRAINT team_name_aliases_alias_norm_key UNIQUE (alias_norm);
ALTER TABLE team_name_aliases ADD CONSTRAINT team_name_aliases_pkey PRIMARY KEY (id);
ALTER TABLE tournament_fixtures ADD CONSTRAINT tournament_fixtures_pkey PRIMARY KEY (id);
ALTER TABLE tournament_fixtures ADD CONSTRAINT tournament_fixtures_single_outcome_chk CHECK (((NOT (is_forfeit_home AND is_forfeit_away)) AND (NOT ((is_forfeit_home OR is_forfeit_away) AND (is_draw_home OR is_draw_away))) AND (is_draw_home = is_draw_away)));
ALTER TABLE tournament_schedules ADD CONSTRAINT tournament_schedules_pkey PRIMARY KEY (id);
ALTER TABLE tournament_teams ADD CONSTRAINT tournament_teams_pkey PRIMARY KEY (id);
ALTER TABLE tournament_teams ADD CONSTRAINT tournament_teams_tournament_id_guild_id_key UNIQUE (tournament_id, guild_id);
ALTER TABLE tournaments ADD CONSTRAINT tournaments_format_check CHECK (((format)::text = ANY ((ARRAY['5v5'::character varying, '6v6'::character varying, '8v8'::character varying])::text[])));
ALTER TABLE tournaments ADD CONSTRAINT tournaments_pkey PRIMARY KEY (id);
ALTER TABLE tournaments ADD CONSTRAINT tournaments_status_check CHECK (((status)::text = ANY ((ARRAY['active'::character varying, 'ended'::character varying, 'archived'::character varying])::text[])));

-- ===== Indexes =====
CREATE INDEX idx_active_match_contexts_guild_pair ON public.active_match_contexts USING btree (team1_guild_id, team2_guild_id);
CREATE INDEX idx_active_match_contexts_name_pair ON public.active_match_contexts USING btree (team1_name_norm, team2_name_norm);
CREATE INDEX idx_active_match_contexts_open_created ON public.active_match_contexts USING btree (created_at DESC) WHERE (finished_at IS NULL);
CREATE INDEX idx_active_match_contexts_server ON public.active_match_contexts USING btree (game_server_id, created_at DESC) WHERE (finished_at IS NULL);
CREATE INDEX idx_active_match_contexts_tournament_fixture ON public.active_match_contexts USING btree (tournament_id, fixture_id);
CREATE INDEX idx_servers_active ON public.ios_servers USING btree (is_active) WHERE (is_active = true);
CREATE INDEX idx_servers_name ON public.ios_servers USING btree (name);
CREATE INDEX idx_iosca_players_linked_steam_ids_gin ON public.iosca_players USING gin (linked_steam_ids);
CREATE INDEX idx_players_discord_id ON public.iosca_players USING btree (discord_id);
CREATE INDEX idx_players_display_main_role_rating ON public.iosca_players USING btree (display_main_role_rating DESC);
CREATE INDEX idx_players_last_match_at ON public.iosca_players USING btree (last_match_at DESC);
CREATE INDEX idx_players_main_role ON public.iosca_players USING btree (main_role);
CREATE INDEX idx_players_name ON public.iosca_players USING btree (discord_name);
CREATE INDEX idx_players_rating ON public.iosca_players USING btree (rating DESC);
CREATE INDEX idx_iosca_teams_vice_captain_ids_gin ON public.iosca_teams USING gin (vice_captain_ids);
CREATE INDEX idx_teams_captain ON public.iosca_teams USING btree (captain_id);
CREATE INDEX idx_teams_mix ON public.iosca_teams USING btree (is_mix_team) WHERE (is_mix_team = true);
CREATE INDEX idx_teams_name ON public.iosca_teams USING btree (guild_name);
CREATE INDEX idx_teams_national ON public.iosca_teams USING btree (is_national_team) WHERE (is_national_team = true);
CREATE INDEX idx_teams_players ON public.iosca_teams USING gin (players);
CREATE INDEX idx_match_events_location ON public.match_events USING btree (event_type, norm_x, norm_y);
CREATE INDEX idx_match_events_match_type ON public.match_events USING btree (match_stats_id, event_type);
CREATE INDEX idx_match_events_player_type ON public.match_events USING btree (player1_steam_id, event_type);
CREATE INDEX idx_match_events_team_type ON public.match_events USING btree (team, event_type);
CREATE INDEX idx_match_import_skips_datetime ON public.match_import_skips USING btree (match_datetime);
CREATE INDEX idx_match_stats_away_team ON public.match_stats USING btree (away_guild_id);
CREATE INDEX idx_match_stats_away_team_name ON public.match_stats USING btree (away_team_name);
CREATE INDEX idx_match_stats_datetime ON public.match_stats USING btree (datetime DESC);
CREATE INDEX idx_match_stats_game_type ON public.match_stats USING btree (game_type);
CREATE INDEX idx_match_stats_home_team ON public.match_stats USING btree (home_guild_id);
CREATE INDEX idx_match_stats_home_team_name ON public.match_stats USING btree (home_team_name);
CREATE INDEX idx_match_stats_match_id ON public.match_stats USING btree (match_id);
CREATE INDEX idx_match_stats_source_filename ON public.match_stats USING btree (source_filename);
CREATE UNIQUE INDEX uq_match_stats_match_id ON public.match_stats USING btree (match_id);
CREATE INDEX idx_match_stats_exclusions_enabled ON public.match_stats_exclusions USING btree (exclude_from_stats);
CREATE INDEX idx_player_match_data_goals ON public.player_match_data USING btree (goals DESC);
CREATE INDEX idx_player_match_data_match ON public.player_match_data USING btree (match_id);
CREATE INDEX idx_player_match_data_player ON public.player_match_data USING btree (steam_id);
CREATE INDEX idx_player_match_data_position ON public.player_match_data USING btree ("position");
CREATE INDEX idx_player_match_data_team ON public.player_match_data USING btree (guild_id);
CREATE INDEX idx_pmd_match_perf_lookup ON public.player_match_data USING btree (match_id, is_match_mvp, match_rating DESC);
CREATE INDEX idx_player_match_stat_exclusions_match ON public.player_match_stat_exclusions USING btree (match_stats_id);
CREATE INDEX idx_player_rating_history_player_time ON public.player_rating_history USING btree (steam_id, rating_run_at DESC);
CREATE INDEX idx_player_rating_history_run ON public.player_rating_history USING btree (rating_run_at DESC);
CREATE INDEX idx_server_assets_discord_id ON public.server_assets USING btree (discord_id);
CREATE INDEX idx_server_assets_guild ON public.server_assets USING btree (guild_id);
CREATE INDEX idx_server_assets_type ON public.server_assets USING btree (asset_type);
CREATE INDEX idx_team_lineups_channel ON public.team_lineups USING btree (channel_id);
CREATE INDEX idx_team_lineups_guild ON public.team_lineups USING btree (guild_id);
CREATE INDEX idx_team_name_aliases_guild_id ON public.team_name_aliases USING btree (guild_id);
CREATE INDEX idx_tournament_fixtures_league_week ON public.tournament_fixtures USING btree (tournament_id, league_key, week_number);
CREATE INDEX idx_tournament_fixtures_open ON public.tournament_fixtures USING btree (tournament_id, is_active, is_played);
CREATE INDEX idx_tournament_fixtures_stage_round ON public.tournament_fixtures USING btree (tournament_id, stage_type, round_number, bracket_slot, id);
CREATE INDEX idx_tournament_fixtures_tournament ON public.tournament_fixtures USING btree (tournament_id);
CREATE INDEX idx_tournament_fixtures_week ON public.tournament_fixtures USING btree (tournament_id, week_number);
CREATE UNIQUE INDEX uniq_tournament_fixtures_played_match ON public.tournament_fixtures USING btree (played_match_stats_id) WHERE (played_match_stats_id IS NOT NULL);
CREATE INDEX idx_tournament_schedules_fixture ON public.tournament_schedules USING btree (fixture_id);
CREATE INDEX idx_tournament_schedules_slot ON public.tournament_schedules USING btree (tournament_id, slot_start);
CREATE INDEX idx_tournament_schedules_tournament ON public.tournament_schedules USING btree (tournament_id);
CREATE UNIQUE INDEX uniq_tournament_confirmed_server_slot ON public.tournament_schedules USING btree (server_name, slot_start) WHERE (status = 'confirmed'::text);
CREATE UNIQUE INDEX uq_schedules_server_slot ON public.tournament_schedules USING btree (server_name, slot_start) WHERE (status = ANY (ARRAY['pending'::text, 'countered'::text, 'confirmed'::text]));
CREATE INDEX idx_tournament_teams_league ON public.tournament_teams USING btree (tournament_id, league_key);
CREATE INDEX idx_tournament_status ON public.tournaments USING btree (status);

-- ===== Foreign keys =====
ALTER TABLE active_match_contexts ADD CONSTRAINT active_match_contexts_game_server_id_fkey FOREIGN KEY (game_server_id) REFERENCES ios_servers(id) ON DELETE SET NULL;
ALTER TABLE active_match_contexts ADD CONSTRAINT active_match_contexts_match_stats_id_fkey FOREIGN KEY (match_stats_id) REFERENCES match_stats(id) ON DELETE SET NULL;
ALTER TABLE match_events ADD CONSTRAINT match_events_match_stats_id_fkey FOREIGN KEY (match_stats_id) REFERENCES match_stats(id) ON DELETE CASCADE;
ALTER TABLE match_stats ADD CONSTRAINT match_stats_away_guild_id_fkey FOREIGN KEY (away_guild_id) REFERENCES iosca_teams(guild_id) ON DELETE SET NULL;
ALTER TABLE match_stats ADD CONSTRAINT match_stats_home_guild_id_fkey FOREIGN KEY (home_guild_id) REFERENCES iosca_teams(guild_id) ON DELETE SET NULL;
ALTER TABLE match_stats_exclusions ADD CONSTRAINT match_stats_exclusions_match_stats_id_fkey FOREIGN KEY (match_stats_id) REFERENCES match_stats(id) ON DELETE CASCADE;
ALTER TABLE player_match_data ADD CONSTRAINT player_match_data_guild_id_fkey FOREIGN KEY (guild_id) REFERENCES iosca_teams(guild_id) ON DELETE SET NULL;
ALTER TABLE player_match_data ADD CONSTRAINT player_match_data_match_id_fkey FOREIGN KEY (match_id) REFERENCES match_stats(match_id) ON DELETE CASCADE;
ALTER TABLE player_match_stat_exclusions ADD CONSTRAINT player_match_stat_exclusions_match_stats_id_fkey FOREIGN KEY (match_stats_id) REFERENCES match_stats(id) ON DELETE CASCADE;
ALTER TABLE team_name_aliases ADD CONSTRAINT team_name_aliases_guild_id_fkey FOREIGN KEY (guild_id) REFERENCES iosca_teams(guild_id) ON DELETE CASCADE;
ALTER TABLE tournament_fixtures ADD CONSTRAINT tournament_fixtures_played_match_stats_id_fkey FOREIGN KEY (played_match_stats_id) REFERENCES match_stats(id) ON DELETE SET NULL;
ALTER TABLE tournament_fixtures ADD CONSTRAINT tournament_fixtures_tournament_id_fkey FOREIGN KEY (tournament_id) REFERENCES tournaments(id) ON DELETE CASCADE;
ALTER TABLE tournament_schedules ADD CONSTRAINT tournament_schedules_fixture_id_fkey FOREIGN KEY (fixture_id) REFERENCES tournament_fixtures(id) ON DELETE CASCADE;
ALTER TABLE tournament_schedules ADD CONSTRAINT tournament_schedules_tournament_id_fkey FOREIGN KEY (tournament_id) REFERENCES tournaments(id) ON DELETE CASCADE;
ALTER TABLE tournament_teams ADD CONSTRAINT tournament_teams_guild_id_fkey FOREIGN KEY (guild_id) REFERENCES iosca_teams(guild_id) ON DELETE SET NULL;
ALTER TABLE tournament_teams ADD CONSTRAINT tournament_teams_tournament_id_fkey FOREIGN KEY (tournament_id) REFERENCES tournaments(id) ON DELETE CASCADE;

-- ===== Triggers =====
CREATE TRIGGER update_servers_updated_at BEFORE UPDATE ON public.ios_servers FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_iosca_players_updated_at BEFORE UPDATE ON public.iosca_players FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_teams_updated_at BEFORE UPDATE ON public.iosca_teams FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_main_discord_updated_at BEFORE UPDATE ON public.main_discord FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER trg_apply_match_team_alias_mapping BEFORE INSERT OR UPDATE OF home_team_name, away_team_name, home_guild_id, away_guild_id ON public.match_stats FOR EACH ROW EXECUTE FUNCTION apply_match_team_alias_mapping();
CREATE TRIGGER update_match_stats_updated_at BEFORE UPDATE ON public.match_stats FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_player_match_data_updated_at BEFORE UPDATE ON public.player_match_data FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER trg_team_name_aliases_updated_at BEFORE UPDATE ON public.team_name_aliases FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER update_tournament_schedules_updated_at BEFORE UPDATE ON public.tournament_schedules FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_tournaments_updated_at BEFORE UPDATE ON public.tournaments FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- ===== Views (the bot re-creates these on startup; keep both in step) =====
CREATE VIEW counted_match_stats WITH (security_invoker = on) AS
SELECT ms.id,
    ms.match_id,
    ms.datetime,
    ms.home_guild_id,
    ms.away_guild_id,
    ms.home_score,
    ms.away_score,
    ms.game_type,
    ms.home_lineup,
    ms.away_lineup,
    ms.substitutions,
    ms.extratime,
    ms.penalties,
    ms.created_at,
    ms.updated_at,
    ms.home_team_name,
    ms.away_team_name,
    ms.source_filename,
    ms.match_summary_home,
    ms.match_summary_away,
    ms.comeback_flag
   FROM match_stats ms
     LEFT JOIN match_stats_exclusions mse ON mse.match_stats_id = ms.id
  WHERE NOT COALESCE(mse.exclude_from_stats, false);

CREATE VIEW counted_player_match_data WITH (security_invoker = on) AS
SELECT pmd.id,
    pmd.match_id,
    pmd.steam_id,
    pmd.guild_id,
    pmd."position",
    pmd.goals,
    pmd.assists,
    pmd.second_assists,
    pmd.shots,
    pmd.shots_on_goal,
    pmd.passes_completed,
    pmd.passes_attempted,
    pmd.chances_created,
    pmd.key_passes,
    pmd.interceptions,
    pmd.tackles,
    pmd.sliding_tackles_completed,
    pmd.fouls,
    pmd.yellow_cards,
    pmd.red_cards,
    pmd.keeper_saves,
    pmd.keeper_saves_caught,
    pmd.goals_conceded,
    pmd.offsides,
    pmd.own_goals,
    pmd.time_played,
    pmd.time_gk,
    pmd.time_def,
    pmd.time_mid,
    pmd.time_att,
    pmd.distance_covered,
    pmd.pass_accuracy,
    pmd.created_at,
    pmd.updated_at,
    pmd.fouls_suffered,
    pmd.free_kicks,
    pmd.penalties,
    pmd.corners,
    pmd.throw_ins,
    pmd.goal_kicks,
    pmd.possession,
    pmd.event_timestamps,
    pmd.player_name,
    pmd.status,
    pmd.clutch_actions,
    pmd.sub_impact,
    pmd.guild_team_name,
    pmd.match_rating,
    pmd.is_match_mvp,
    pmd.mvp_score,
    pmd.mvp_key_stats,
    pmd.is_single_keeper,
    pmd.opponent_conceded
   FROM player_match_data pmd
     LEFT JOIN match_stats ms ON pmd.match_id::text = ms.match_id::text OR
        CASE
            WHEN pmd.match_id::text ~ '^[0-9]+$'::text THEN pmd.match_id::bigint
            ELSE NULL::bigint
        END = ms.id::bigint
     LEFT JOIN match_stats_exclusions mse ON mse.match_stats_id = ms.id
     LEFT JOIN player_match_stat_exclusions pmse ON pmse.match_stats_id = ms.id AND lower(btrim(pmse.steam_id::text)) = lower(btrim(pmd.steam_id::text))
  WHERE NOT COALESCE(mse.exclude_from_stats, false) AND NOT COALESCE(pmse.exclude_from_stats, false);

-- ===== Lock out Supabase's public API =====
-- The bot connects as the table owner, which ignores row level security. These
-- stop anyone holding the project's anon key from reading or changing anything.
ALTER TABLE main_discord ENABLE ROW LEVEL SECURITY;
ALTER TABLE ios_servers ENABLE ROW LEVEL SECURITY;
ALTER TABLE server_assets ENABLE ROW LEVEL SECURITY;
ALTER TABLE iosca_players ENABLE ROW LEVEL SECURITY;
ALTER TABLE iosca_teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE team_name_aliases ENABLE ROW LEVEL SECURITY;
ALTER TABLE team_lineups ENABLE ROW LEVEL SECURITY;
ALTER TABLE challenge_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE match_stats ENABLE ROW LEVEL SECURITY;
ALTER TABLE player_match_data ENABLE ROW LEVEL SECURITY;
ALTER TABLE match_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE match_import_skips ENABLE ROW LEVEL SECURITY;
ALTER TABLE match_stats_exclusions ENABLE ROW LEVEL SECURITY;
ALTER TABLE player_match_stat_exclusions ENABLE ROW LEVEL SECURITY;
ALTER TABLE player_rating_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE tournaments ENABLE ROW LEVEL SECURITY;
ALTER TABLE tournament_teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE tournament_fixtures ENABLE ROW LEVEL SECURITY;
ALTER TABLE tournament_schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE active_match_contexts ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
        REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
        REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon, authenticated;
        ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated;
        ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon, authenticated;
    END IF;
END $$;

COMMIT;
