# Release-stress plan. Edited as data: add a step here, no code change needed.
#
# Every step: Name (unique), Group, Do, plus per-kind keys. A Group starts and ends on the main menu
# (the runner verifies it, and backs out if a step fails; the rest of that group is then SKIPped).
#
# Do kinds:
#   click     T = button name on the active screen (use the harness: enumerate with the uiperf trigger
#             "__ENUMERATE__" and read openshim.log to find names). Waits for the shell transition.
#             Budget = name of an entry in Budgets (default Transition). Expect='none' = no transition expected.
#   back      T = Back button name, or omitted for the shell back (__BACK__). Budget defaults to BackOut.
#   UnrespS   per-step override of UnresponsiveSeconds; justify it in a comment on the step.
#   clickxy   X,Y in the 1280x720 client area. Only for list boxes the harness cannot address, and never
#             to pick content: rows shift whenever an addon is installed.
#   pickcampaign  Campaign = exact missionName in the Custom Campaign list. The row comes from this launch's
#             own campaign INIs (BZLogger "MOD FOUND" lines, one row per missionName as the game shows it,
#             ordinal sort), clicked at X (427), Y0 (179) + RowH (12) * row. Missing, past MaxRows (20),
#             or a name backed by INIs that differ = FIXTURE (identical copies count as one row).
#   text      Text = characters typed into the focused field.   key  VK = virtual key code.
#   wait      Seconds.   snapshot  Label.
#   mission   T = launch button (default Launch), PlayS = seconds of play (default MissionPlaySeconds),
#             LoadBudgetS. Waits for load, plays, ESC > Abort Mission, waits for the main menu, snapshots.
#             ExpectSource = 'cr' (the .bzn came from the CR mod folder; ExpectBzn = its file name) or 'stock'
#             (no addon/mod .bzn), read from openshim.log "[BZN] Loose map source". A mismatch skips the play,
#             records a FIXTURE step (not a product FAIL) and reruns the group once; a second miss is a
#             FIXTURE anomaly and the run cannot qualify.
#
# Budgets are wall seconds from sending the trigger to the last shell "transition end" line.
@{
    Settings = @{
        Width = '1280'; Height = '720'
        # Options that ship off by default, on for the whole run so their code loads, plays and quits cleanly.
        OpenShimIni = @{
            'Gameplay/TugPiloted' = '1'; 'Gameplay/RtsPersonOrders' = '1'; 'Gameplay/RtsGunTowerOrders' = '1'
            'Diagnostics/GameStateBroadcast' = '1'; 'Diagnostics/GameStateBroadcastFile' = '1'
            'Skirmish/Ai2' = 'ffa'   # Skirmish group below: second AI as free-for-all
            'Skirmish/LastMap' = 'multst29'   # 3 spawn points; the 2-spawn group steps from here to multst32
        }
    }

    Budgets = @{
        Transition         = 4      # ordinary screen change
        Heavy              = 12     # screens that scan files/maps/lobbies (Instant Action, campaign list, MP staging)
        BackOut            = 1.0    # backing out of a screen (campaign back-out took 23 s before a fix)
        MissionLoad        = 60     # Launch -> first frame
        MissionExit        = 15     # Abort Mission -> main menu
        MenuShownCold      = 120    # launch on an empty shader cache -> first main menu (cold-cache deadlock guard)
        MenuShownWarm      = 90
        MenuReadyCold      = 150    # -> main menu accepts input (launched with /nointro)
        MenuReadyWarm      = 90
        Quit               = 30     # Exit Game -> process gone
        HangSeconds        = 45     # window unresponsive this long = hang (stacks, kill, FAIL)
        UnresponsiveSeconds = 5     # any single unresponsive stretch longer than this fails the step
        MissionPlaySeconds = 60
        MinFps             = 20     # BZLogger "Min FPS" line after a mission load
        GrowthPrivateMB    = 250    # growth across the second-lap mission returns (from the last first-lap return) that fails if also monotonic
        GrowthHandles      = 200
        GrowthGdi          = 50
        GrowthUser         = 50
        GrowthThreads      = 20
    }

    Steps = @(
        # ---------------------------------------------------------------- Options
        @{ Group = 'options'; Name = 'opt_open';   Do = 'click'; T = 'Options_MainScreen' }
        @{ Group = 'options'; Name = 'opt_play';   Do = 'click'; T = 'Play' }
        @{ Group = 'options'; Name = 'opt_play_back';  Do = 'back'; T = 'Back' }
        @{ Group = 'options'; Name = 'opt_gfx';    Do = 'click'; T = 'Graphic' }
        @{ Group = 'options'; Name = 'opt_gfx_back';   Do = 'back'; T = 'Back' }
        @{ Group = 'options'; Name = 'opt_audio';  Do = 'click'; T = 'Audio' }
        @{ Group = 'options'; Name = 'opt_audio_back'; Do = 'back'; T = 'Back' }
        @{ Group = 'options'; Name = 'opt_input';  Do = 'click'; T = 'Input' }
        @{ Group = 'options'; Name = 'opt_input_back'; Do = 'back'; T = 'Back' }
        @{ Group = 'options'; Name = 'osh_open';   Do = 'click'; T = 'OpenShimSettingsMenuButton' }
        @{ Group = 'options'; Name = 'osh_video';    Do = 'click'; T = 'OpenShimHub_Video' }
        @{ Group = 'options'; Name = 'osh_video_back';    Do = 'back'; T = 'OpenShimCategory_Back' }
        @{ Group = 'options'; Name = 'osh_lighting'; Do = 'click'; T = 'OpenShimHub_Lighting' }
        @{ Group = 'options'; Name = 'osh_lighting_back'; Do = 'back'; T = 'OpenShimCategory_Back' }
        @{ Group = 'options'; Name = 'osh_audio';    Do = 'click'; T = 'OpenShimHub_Audio' }
        @{ Group = 'options'; Name = 'osh_audio_back';    Do = 'back'; T = 'OpenShimCategory_Back' }
        @{ Group = 'options'; Name = 'osh_hud';      Do = 'click'; T = 'OpenShimHub_HUD' }
        @{ Group = 'options'; Name = 'osh_hud_back';      Do = 'back'; T = 'OpenShimCategory_Back' }
        @{ Group = 'options'; Name = 'osh_controls'; Do = 'click'; T = 'OpenShimHub_Controls' }
        @{ Group = 'options'; Name = 'osh_controls_back'; Do = 'back'; T = 'OpenShimCategory_Back' }
        @{ Group = 'options'; Name = 'osh_gameplay'; Do = 'click'; T = 'OpenShimHub_Gameplay' }
        @{ Group = 'options'; Name = 'osh_gameplay_back'; Do = 'back'; T = 'OpenShimCategory_Back' }
        @{ Group = 'options'; Name = 'osh_fixes';    Do = 'click'; T = 'OpenShimHub_Fixes' }
        @{ Group = 'options'; Name = 'osh_fixes_back';    Do = 'back'; T = 'OpenShimCategory_Back' }
        @{ Group = 'options'; Name = 'osh_network';  Do = 'click'; T = 'OpenShimHub_Network' }
        @{ Group = 'options'; Name = 'osh_network_back';  Do = 'back'; T = 'OpenShimCategory_Back' }
        @{ Group = 'options'; Name = 'osh_system';   Do = 'click'; T = 'OpenShimHub_System' }
        @{ Group = 'options'; Name = 'osh_system_back';   Do = 'back'; T = 'OpenShimCategory_Back' }
        @{ Group = 'options'; Name = 'osh_hub_back'; Do = 'back'; T = 'OpenShimHub_Back' }
        @{ Group = 'options'; Name = 'opt_close';  Do = 'back'; T = 'Back' }

        # -------------------------------------------------- Main-menu side screens
        @{ Group = 'mainmenu_pages'; Name = 'mods_open';  Do = 'click'; T = 'Mods' }
        @{ Group = 'mainmenu_pages'; Name = 'mods_back';  Do = 'back'; T = 'Back' }
        # openAchievements opens the Steam overlay: no shell screen, nothing to test on GOG.

        # ------------------------------------------------------------- Multiplayer
        # LAN (no sign-in) host; a launch needs a 2nd player, so the staging screen is the end of the road solo.
        @{ Group = 'multiplayer'; Name = 'mp_open';       Do = 'click'; T = 'MultiPlayer_MainScreen'; Budget = 'Heavy' }
        @{ Group = 'multiplayer'; Name = 'mp_lan';        Do = 'click'; T = 'OpenShimPreLobby_LocalTools' }
        @{ Group = 'multiplayer'; Name = 'mp_host_start'; Do = 'click'; T = 'OpenShimLAN_Host'; Budget = 'Heavy' }
        @{ Group = 'multiplayer'; Name = 'mp_continue';   Do = 'click'; T = 'OpenShimPreLobby_Continue'; Budget = 'Heavy' }
        @{ Group = 'multiplayer'; Name = 'mp_create';     Do = 'click'; T = 'Create'; Expect = 'none'; SettleS = 1.5 }
        @{ Group = 'multiplayer'; Name = 'mp_name';       Do = 'text';  Text = 'StressGame' }
        @{ Group = 'multiplayer'; Name = 'mp_staging';    Do = 'click'; T = 'RightAlertButton'; Budget = 'Heavy' }
        @{ Group = 'multiplayer'; Name = 'mp_pick_map';   Do = 'clickxy'; X = 320; Y = 135; SettleS = 2 }
        @{ Group = 'multiplayer'; Name = 'mp_ready';      Do = 'click'; T = 'Create'; Expect = 'none'; SettleS = 2 }
        @{ Group = 'multiplayer'; Name = 'mp_idle';       Do = 'wait'; Seconds = 10 }
        @{ Group = 'multiplayer'; Name = 'mp_staging_back'; Do = 'back'; T = 'Back'; Budget = 'Transition' }
        @{ Group = 'multiplayer'; Name = 'mp_lounge_back';  Do = 'back'; T = 'Back'; Budget = 'Transition' }
        @{ Group = 'multiplayer'; Name = 'mp_lan_again';  Do = 'click'; T = 'OpenShimPreLobby_LocalTools' }
        @{ Group = 'multiplayer'; Name = 'mp_host_stop';  Do = 'click'; T = 'OpenShimLAN_Stop'; Expect = 'none'; SettleS = 2 }
        @{ Group = 'multiplayer'; Name = 'mp_lan_back';   Do = 'back'; T = 'OpenShimLAN_Back' }
        # Stopping the LAN host keeps Network/Server=LAN by design, so the lobby socket would retry the dead host every 7 s for the rest of the run.
        @{ Group = 'multiplayer'; Name = 'mp_server_rebellion'; Do = 'click'; T = 'OpenShimPreLobby_ServerRebellion'; Expect = 'none'; SettleS = 1 }
        @{ Group = 'multiplayer'; Name = 'mp_prelobby_back'; Do = 'back'; T = 'OpenShimPreLobby_Back'; Budget = 'Transition' }

        # ------------------------------------------------------------ Single Player
        @{ Group = 'singleplayer'; Name = 'sp_open';      Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'singleplayer'; Name = 'sp_options';   Do = 'click'; T = 'Options_SinglePlayer' }
        @{ Group = 'singleplayer'; Name = 'sp_options_back'; Do = 'back'; T = 'Back' }
        # Instant Action builds its map list in one main-thread pass (~6 s unresponsive on a full addon set, 2026-11-07). Known, not new.
        @{ Group = 'singleplayer'; Name = 'sp_instant';   Do = 'click'; T = 'Instant'; Budget = 'Heavy'; UnrespS = 10 }
        @{ Group = 'singleplayer'; Name = 'sp_instant_back'; Do = 'back'; T = 'Back' }
        # TRO swaps the page's campaign set in place (no shell screen); toggle twice to restore the 98 set.
        @{ Group = 'singleplayer'; Name = 'sp_tro';       Do = 'click'; T = 'TRO'; Expect = 'none'; SettleS = 1.5 }
        @{ Group = 'singleplayer'; Name = 'sp_tro_off';   Do = 'click'; T = 'TRO'; Expect = 'none'; SettleS = 1.5 }
        @{ Group = 'singleplayer'; Name = 'sp_usa';       Do = 'click'; T = 'USAMission_SinglePlayer' }
        @{ Group = 'singleplayer'; Name = 'sp_usa_back';  Do = 'back'; T = 'Back' }
        @{ Group = 'singleplayer'; Name = 'sp_bd';        Do = 'click'; T = 'BDMission_SinglePlayer' }
        @{ Group = 'singleplayer'; Name = 'sp_bd_back';   Do = 'back'; T = 'Back' }
        @{ Group = 'singleplayer'; Name = 'sp_ussr';      Do = 'click'; T = 'USSRMission_SinglePlayer' }
        @{ Group = 'singleplayer'; Name = 'sp_ussr_back'; Do = 'back'; T = 'Back' }
        @{ Group = 'singleplayer'; Name = 'sp_ch';        Do = 'click'; T = 'CHMission_SinglePlayer' }
        @{ Group = 'singleplayer'; Name = 'sp_ch_back';   Do = 'back'; T = 'Back' }
        @{ Group = 'singleplayer'; Name = 'sp_training';  Do = 'click'; T = 'trainingMission_SinglePlayer' }
        @{ Group = 'singleplayer'; Name = 'sp_training_back'; Do = 'back'; T = 'Back' }
        @{ Group = 'singleplayer'; Name = 'sp_load';      Do = 'click'; T = 'LoadMission_SinglePlayer' }
        @{ Group = 'singleplayer'; Name = 'sp_load_back'; Do = 'back'; T = 'Back' }
        # Custom Campaign list > Campaign Reimagined: NSDF > enter, then back out twice (23 s back-out regression guard)
        @{ Group = 'singleplayer'; Name = 'sp_campaigns'; Do = 'click'; T = 'CampaignLaunch'; Budget = 'Heavy' }
        @{ Group = 'singleplayer'; Name = 'sp_camp_pick_cr'; Do = 'pickcampaign'; Campaign = 'Campaign Reimagined: NSDF'; SettleS = 1.5 }
        @{ Group = 'singleplayer'; Name = 'sp_camp_enter_cr'; Do = 'click'; T = 'Launch'; Budget = 'Heavy' }
        # Back-out from the CR campaign rebuilds the stock campaign list (~17k FindFirst file scan, ~5.5 s, 2026-11-07). Known, not new.
        @{ Group = 'singleplayer'; Name = 'sp_camp_enter_back'; Do = 'back'; T = 'Back'; Budget = 'Heavy'; UnrespS = 10 }
        @{ Group = 'singleplayer'; Name = 'sp_camp_list_back'; Do = 'back'; T = 'Back' }
        @{ Group = 'singleplayer'; Name = 'sp_back';      Do = 'back'; T = 'Back_SinglePlayer' }

        # ---------------------------------------------------------------- Missions
        # 1. stock campaign (NSDF mission 1)
        @{ Group = 'mission_stock'; Name = 'ms_sp';     Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_stock'; Name = 'ms_usa';    Do = 'click'; T = 'USAMission_SinglePlayer' }
        @{ Group = 'mission_stock'; Name = 'mission_stock'; Do = 'mission'; T = 'Launch'; ExpectSource = 'stock' }
        # 2. CR campaign, the NSDF mission the player's progress opens (any misn<digit>*cr.bzn; not misns*, the CCA ones)
        @{ Group = 'mission_cr1'; Name = 'mc1_sp';      Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_cr1'; Name = 'mc1_list';    Do = 'click'; T = 'CampaignLaunch'; Budget = 'Heavy' }
        @{ Group = 'mission_cr1'; Name = 'mc1_pick';    Do = 'pickcampaign'; Campaign = 'Campaign Reimagined: NSDF'; SettleS = 1.5 }
        @{ Group = 'mission_cr1'; Name = 'mc1_enter';   Do = 'click'; T = 'Launch'; Budget = 'Heavy' }
        @{ Group = 'mission_cr1'; Name = 'mission_cr1'; Do = 'mission'; T = 'Launch'; ExpectSource = 'cr'; ExpectBzn = 'misn[0-9]*cr.bzn' }
        # 3. A second, different CR map: the Soviet (CCA) campaign's first mission. NSDF mission 2 is not
        #    reachable: it stays locked without campaign progress, and MissionpageDn relaunched mission 1
        #    (misn2bcr, 2026-11-22); the harness must not edit the player's cpProgress.def.
        @{ Group = 'mission_cr2'; Name = 'mc2_sp';      Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_cr2'; Name = 'mc2_list';    Do = 'click'; T = 'CampaignLaunch'; Budget = 'Heavy' }
        @{ Group = 'mission_cr2'; Name = 'mc2_pick';    Do = 'pickcampaign'; Campaign = 'Campaign Reimagined: Soviet (CCA)'; SettleS = 1.5 }
        @{ Group = 'mission_cr2'; Name = 'mc2_enter';   Do = 'click'; T = 'Launch'; Budget = 'Heavy' }
        @{ Group = 'mission_cr2'; Name = 'mission_cr2'; Do = 'mission'; T = 'Launch'; ExpectSource = 'cr'; ExpectBzn = 'misns1cr.bzn' }
        # 4. Campaign Reimagined: Black Dog campaign (its missions are the co-op-capable ports, played solo)
        @{ Group = 'mission_crbd'; Name = 'mb_sp';      Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_crbd'; Name = 'mb_list';    Do = 'click'; T = 'CampaignLaunch'; Budget = 'Heavy' }
        @{ Group = 'mission_crbd'; Name = 'mb_pick';    Do = 'pickcampaign'; Campaign = 'Campaign Reimagined: Black Dog'; SettleS = 1.5 }
        @{ Group = 'mission_crbd'; Name = 'mb_enter';   Do = 'click'; T = 'Launch'; Budget = 'Heavy' }
        @{ Group = 'mission_crbd'; Name = 'mission_crbd'; Do = 'mission'; T = 'Launch'; ExpectSource = 'cr'; ExpectBzn = 'bd01cr.bzn' }
        # 5. Instant Action
        @{ Group = 'mission_instant'; Name = 'mi_sp';   Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_instant'; Name = 'mi_instant'; Do = 'click'; T = 'Instant'; Budget = 'Heavy' }
        # Row 1 (y 180) is the CR setup map, which ends at once on a debrief; row 2 is a real IA map.
        @{ Group = 'mission_instant'; Name = 'mi_pick'; Do = 'clickxy'; X = 430; Y = 191; SettleS = 1.5 }
        @{ Group = 'mission_instant'; Name = 'mission_instant'; Do = 'mission'; T = 'Launch' }
        # Second lap: the same missions again. The leak gate judges only these returns (from the last
        # first-lap return), because a first visit fills caches that never recur.
        @{ Group = 'mission_stock_l2'; Name = 'ms_sp_l2';     Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_stock_l2'; Name = 'ms_usa_l2';    Do = 'click'; T = 'USAMission_SinglePlayer' }
        @{ Group = 'mission_stock_l2'; Name = 'mission_stock_l2'; Do = 'mission'; T = 'Launch'; ExpectSource = 'stock' }
        # 2. CR campaign, the NSDF mission the player's progress opens (any misn<digit>*cr.bzn; not misns*, the CCA ones)
        @{ Group = 'mission_cr1_l2'; Name = 'mc1_sp_l2';      Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_cr1_l2'; Name = 'mc1_list_l2';    Do = 'click'; T = 'CampaignLaunch'; Budget = 'Heavy' }
        @{ Group = 'mission_cr1_l2'; Name = 'mc1_pick_l2';    Do = 'pickcampaign'; Campaign = 'Campaign Reimagined: NSDF'; SettleS = 1.5 }
        @{ Group = 'mission_cr1_l2'; Name = 'mc1_enter_l2';   Do = 'click'; T = 'Launch'; Budget = 'Heavy' }
        @{ Group = 'mission_cr1_l2'; Name = 'mission_cr1_l2'; Do = 'mission'; T = 'Launch'; ExpectSource = 'cr'; ExpectBzn = 'misn[0-9]*cr.bzn' }
        # 3. A second, different CR map: the Soviet (CCA) campaign's first mission. NSDF mission 2 is not
        #    reachable: it stays locked without campaign progress, and MissionpageDn relaunched mission 1
        #    (misn2bcr, 2026-11-22); the harness must not edit the player's cpProgress.def.
        @{ Group = 'mission_cr2_l2'; Name = 'mc2_sp_l2';      Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_cr2_l2'; Name = 'mc2_list_l2';    Do = 'click'; T = 'CampaignLaunch'; Budget = 'Heavy' }
        @{ Group = 'mission_cr2_l2'; Name = 'mc2_pick_l2';    Do = 'pickcampaign'; Campaign = 'Campaign Reimagined: Soviet (CCA)'; SettleS = 1.5 }
        @{ Group = 'mission_cr2_l2'; Name = 'mc2_enter_l2';   Do = 'click'; T = 'Launch'; Budget = 'Heavy' }
        @{ Group = 'mission_cr2_l2'; Name = 'mission_cr2_l2'; Do = 'mission'; T = 'Launch'; ExpectSource = 'cr'; ExpectBzn = 'misns1cr.bzn' }
        # 4. Campaign Reimagined: Black Dog campaign (its missions are the co-op-capable ports, played solo)
        @{ Group = 'mission_crbd_l2'; Name = 'mb_sp_l2';      Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_crbd_l2'; Name = 'mb_list_l2';    Do = 'click'; T = 'CampaignLaunch'; Budget = 'Heavy' }
        @{ Group = 'mission_crbd_l2'; Name = 'mb_pick_l2';    Do = 'pickcampaign'; Campaign = 'Campaign Reimagined: Black Dog'; SettleS = 1.5 }
        @{ Group = 'mission_crbd_l2'; Name = 'mb_enter_l2';   Do = 'click'; T = 'Launch'; Budget = 'Heavy' }
        @{ Group = 'mission_crbd_l2'; Name = 'mission_crbd_l2'; Do = 'mission'; T = 'Launch'; ExpectSource = 'cr'; ExpectBzn = 'bd01cr.bzn' }
        # 5. Instant Action
        @{ Group = 'mission_instant_l2'; Name = 'mi_sp_l2';   Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_instant_l2'; Name = 'mi_instant_l2'; Do = 'click'; T = 'Instant'; Budget = 'Heavy' }
        # Row 1 (y 180) is the CR setup map, which ends at once on a debrief; row 2 is a real IA map.
        @{ Group = 'mission_instant_l2'; Name = 'mi_pick_l2'; Do = 'clickxy'; X = 430; Y = 191; SettleS = 1.5 }
        @{ Group = 'mission_instant_l2'; Name = 'mission_instant_l2'; Do = 'mission'; T = 'Launch' }

        # ---------------------------------------------------------------- Newer modes (after lap 2: outside the leak gate)
        # Kinds used here: altenter (Cycles, SettleS) posts Alt+Enter; crsetting (Key, Value) edits
        # campaignReimagined_settings.cfg, which the runner backs up and restores byte-exact.
        # 6. Skirmish on a stock IA map, second AI free-for-all (Settings.OpenShimIni Skirmish/Ai2)
        @{ Group = 'mission_skirmish'; Name = 'mk_sp';      Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_skirmish'; Name = 'mk_instant'; Do = 'click'; T = 'Instant'; Budget = 'Heavy' }
        @{ Group = 'mission_skirmish'; Name = 'mk_pick';    Do = 'clickxy'; X = 430; Y = 191; SettleS = 1.5 }
        @{ Group = 'mission_skirmish'; Name = 'mk_screen';  Do = 'click'; T = 'OpenShimSkirmish_Button' }
        @{ Group = 'mission_skirmish'; Name = 'mission_skirmish'; Do = 'mission'; T = 'OpenShimSkirmish_Launch'; PlayS = 90
           # Both AI teams spawn and deploy their Recyclers (they build), and the second AI is free-for-all
           ExpectLog = @('\[SKIRMISH\] AI Recycler at spawn \d+', '\[SKIRMISH\] second AI \(free-for-all\): team 3 \S+ at spawn \d+ \(ok\)',
                         '\[SKIRMISH\] team 2 Recycler deployed: .*\(ok\)', '\[SKIRMISH\] team 3 Recycler deployed: .*\(ok\)') }
        # 6b. Same session: step the Skirmish map from multst29 (3 spawns) to multst32 (2), second AI still
        # free-for-all. No second AI may spawn, get a plan or deploy (and none left over from 6).
        @{ Group = 'mission_skirmish_2spawn'; Name = 'mk2_sp';      Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_skirmish_2spawn'; Name = 'mk2_instant'; Do = 'click'; T = 'Instant'; Budget = 'Heavy' }
        @{ Group = 'mission_skirmish_2spawn'; Name = 'mk2_pick';    Do = 'clickxy'; X = 430; Y = 191; SettleS = 1.5 }
        @{ Group = 'mission_skirmish_2spawn'; Name = 'mk2_screen';  Do = 'click'; T = 'OpenShimSkirmish_Button' }
        @{ Group = 'mission_skirmish_2spawn'; Name = 'mk2_next1';   Do = 'click'; T = 'OpenShimSkirmish_Next8'; Expect = 'none' }
        @{ Group = 'mission_skirmish_2spawn'; Name = 'mk2_next2';   Do = 'click'; T = 'OpenShimSkirmish_Next8'; Expect = 'none' }
        @{ Group = 'mission_skirmish_2spawn'; Name = 'mission_skirmish_2spawn'; Do = 'mission'; T = 'OpenShimSkirmish_Launch'; PlayS = 45
           ExpectLog = @('multst32\.bzn', '\[SKIRMISH\] second AI off: the map has 2 spawn points', '\[SKIRMISH\] team 2 Recycler deployed: .*\(ok\)')
           RejectLog = @('\[SKIRMISH\] second AI \(', 'SetAIP\([^,]+, 3\)', '\[SKIRMISH\] team 3 Recycler deployed') }
        # 7. CR NSDF mission with PDA Enemy AI = Classic (2); set back to Enhanced (1) after it
        @{ Group = 'mission_cr_classic'; Name = 'mcc_set';   Do = 'crsetting'; Key = 'EnemyAI'; Value = '2' }
        @{ Group = 'mission_cr_classic'; Name = 'mcc_sp';    Do = 'click'; T = 'SinglePlayer_MainScreen' }
        @{ Group = 'mission_cr_classic'; Name = 'mcc_list';  Do = 'click'; T = 'CampaignLaunch'; Budget = 'Heavy' }
        @{ Group = 'mission_cr_classic'; Name = 'mcc_pick';  Do = 'pickcampaign'; Campaign = 'Campaign Reimagined: NSDF'; SettleS = 1.5 }
        @{ Group = 'mission_cr_classic'; Name = 'mcc_enter'; Do = 'click'; T = 'Launch'; Budget = 'Heavy' }
        @{ Group = 'mission_cr_classic'; Name = 'mission_cr_classic'; Do = 'mission'; T = 'Launch'; ExpectSource = 'cr'; ExpectBzn = 'misn[0-9]*cr.bzn' }
        @{ Group = 'mission_cr_classic'; Name = 'mcc_reset'; Do = 'crsetting'; Key = 'EnemyAI'; Value = '1' }
        # 8. Display changes (BZR #1314): Alt+Enter twice on the main menu, then twice more
        @{ Group = 'display'; Name = 'disp_menu';  Do = 'altenter'; Cycles = 2 }
        @{ Group = 'display'; Name = 'disp_menu2'; Do = 'altenter'; Cycles = 2 }
    )
}
