# Emulators and profile data folders

How Gargosy points each emulator at the profile's own folder (spec §6). That folder is `<data>` below, meaning `userdata\profiles\<id>\emulators\<emulatorId>\`.

- **Checked by hand on 2026-10-08.** Each emulator was a copy of the user's install from `C:\Retro\emulators`, run from `%TEMP%`.
- **How each probe worked:** start the copy with the arguments below, wait about 12 s, close it politely so it saves its settings, then compare.
- **What "pass" means:** files appeared in `<data>`, and nothing next to the exe was created or changed.
- **Mechanisms:**
  - `arg`: a command-line argument at launch.
  - `settings`: Gargosy writes a file or keys into the emulator's own folder just before launch. This is safe because only one emulator runs at a time.
  - `link` (issue #8): for an emulator that only reads a folder **next to its exe** (else `%APPDATA%`, asked of Windows directly, so `sandboxedPlatform()` can't redirect it). Before each launch, and before a pull, that folder in `emulators\<emu>\` is a directory junction to the same folder in `<data>`; the emulator writes straight into the profile. `LinkedFolderConfig` in `lib/emulators/linked_folder_config.dart`, `pointFolderLink` in `folder_link.dart`.
    - A junction needs no admin rights and works on any NTFS drive; on FAT32/exFAT the launch is refused, saying why (`FolderLinkUnsupported`), and nothing is moved: when a folder or file is in the link's place, a test link (`.gargosy-linktest`) is made and removed first (#49).
    - A real folder already there (an imported install with data, or a release zip that ships one) is never deleted. It becomes the profile's own folder when that has no files yet; otherwise it goes once into `userdata\templates\<emu>\<folder>` (new profiles start from it), and after that into `userdata\app\set-aside\<emu>\<folder>`. A link pointing anywhere else is re-pointed.
    - *Remove emulator*, *Update* and *Import* remove the links in the install first, so none can reach a profile's data; finding the exe never walks through a link.
    - After a crash the link still points at the last profile, and the next launch re-points it. **Run outside Gargosy, the emulator uses the last profile's data.**
    - Planned for: Eden and Azahar (`user\`), Cemu and melonDS (`portable\`): #12–#15.

| emulatorId | Version | Mechanism | Exact args / file + keys | Settings follow profile | Saves land in | Evidence |
|---|---|---|---|---|---|---|
| dolphin | (no version resource; `Dolphin-x64` build) | arg | `--user="<data>"` | yes (`Config\Dolphin.ini` etc. in `<data>`) | `<data>\GC`, `<data>\Wii` | pass; works even with `portable.txt` next to the exe |
| pcsx2 | 2.8.2.0 | arg | `-datapath "<data>"`, and the install must have **no** `portable.txt` / `portable.ini` (portable mode overrides `-datapath`, as `-help` says) | yes (`<data>\PCSX2\inis\PCSX2.ini`) | `<data>\PCSX2\memcards`, `<data>\PCSX2\sstates` | first run with `portable.txt` failed (wrote to the exe folder); pass once it was removed. PCSX2 adds a `PCSX2\` level inside `<data>` |
| retroarch | (no version resource) | arg | `--config="<data>\retroarch.cfg"`, with a cfg that sets `savefile_directory`, `savestate_directory`, `system_directory`, `playlist_directory`, `content_history_directory`, `input_remapping_directory`, `rgui_config_directory`, `log_dir` under `<data>`, plus `core_info_cache_enable = "false"` | yes (the whole `retroarch.cfg`, saved on exit) | `<data>\saves`, `<data>\states` | pass. With only the three save keys, it still wrote playlists and `core_info.cache` next to the exe (paths starting `:\` are relative to the exe) |
| mame | 0.289 | arg | `-inipath "<data>" -homepath "<data>" -cfg_directory "<data>\cfg" -nvram_directory "<data>\nvram" -state_directory "<data>\sta" -input_directory "<data>\inp" -snapshot_directory "<data>\snap" -diff_directory "<data>\diff" -comment_directory "<data>\comments"` | yes (`cfg\default.cfg`, `ui.ini`) | `<data>\nvram`, `<data>\sta` | pass |
| xenia_canary | (no version resource) | arg | `--content_root="<data>\content" --storage_root="<data>\storage" --cache_root="<data>\cache" --log_file="<data>\xenia.log"` | yes (`storage\xenia-canary.config.toml`) | `<data>\content` (game saves are content) | pass. Without `--log_file`, `xenia.log` was written next to the exe |
| ares | v148 (folder name) | arg | `--settings-file "<data>\settings.bml" --setting Paths/Saves="<data>\saves\" --setting Paths/Firmware="<data>\firmware\"` | yes (`settings.bml`), except the window layout | `<data>\saves` | pass, except that `hiro\windows.bml` (window positions) is still written next to the exe. Harmless: no saves or settings |
| ppsspp | v1.20.4 | settings | `installed.txt` next to the exe containing the full `<data>` path, and **no** `memstick\` folder next to the exe (that one forces portable mode) | yes (`PSP\SYSTEM\ppsspp.ini` lives on the memory stick) | `<data>\PSP\SAVEDATA`, `<data>\PSP\PPSSPP_STATE` | pass. `memstick_dir.txt` was ignored, and with `memstick\` present everything went there |
| duckstation | 0.1.11894 | settings | `settings.ini` next to the exe (`portable.txt` install): `[MemoryCards] Directory`, `[Folders] Cache, Cheats, Covers, GameIcons, GameSettings, InputProfiles, Patches, SaveStates, Screenshots, Shaders, Subchannels, Textures, UserResources, Videos` set to absolute paths under `<data>` | **no**: `settings.ini` itself stays next to the exe. `-help` has no settings or data path argument | `<data>\memcards`, `<data>\savestates` | pass for folders (all 14 created in `<data>`, nothing new next to the exe) |
| mgba | 0.10.5 | arg | `-C savegamePath="<data>\saves" -C savestatePath="<data>\states"` (transient, not saved to `config.ini`) | **no**: `config.ini` / `qt.ini` stay next to the exe (`portable.ini` install) | `<data>\saves`, `<data>\states` | the overrides were not written into the shared `config.ini`. Saves under `<data>` not seen yet: no game was run |
| flycast | v2.7-1 | arg | `-config config:Dreamcast.SavePath=<data>\saves,config:Dreamcast.VMUPath=<data>\vmu,config:Dreamcast.SavestatePath=<data>\states` (transient) | **no**: `emu.cfg` stays next to the exe | `<data>\vmu`, `<data>\states` | the transient values were not saved to `emu.cfg`. VMU files under `<data>` not seen yet: no game was run |
| xemu | 0.8.136 | arg | `-config_path "<data>\xemu.toml"`, and in that toml `[sys.files] eeprom_path` and `hdd_path` under `<data>` (the first launch copies `bios\xbox_hdd.qcow2` there, never replaced after), and `bootrom_path` / `flashrom_path` to `bios\mcpx_1.0.bin` / `bios\Complex_4627.bin` unless the profile names files that exist | yes (`xemu.toml`) | inside the HDD image at `hdd_path` (Xbox saves live on the virtual disk) | pass for the config. The default `eeprom_path` points at `%APPDATA%\xemu`, so it **must** be set in the profile's toml |

## Not probed (not installed in `C:\Retro\emulators`)

These rows come from the emulators' documentation and from Freegosy, not from a run. Each must be probed when Gargosy installs the emulator, and dropped from v1 if it fails.

| emulatorId | Expected mechanism (to verify) |
|---|---|
| ryujinx | **arg** (#9, built, not probed): `-r "<data>"` (Ryubing's `CommandLineState.cs`; without it, `portable\` next to the exe, else `%APPDATA%\Ryujinx`). `prod.keys`/`title.keys` from `bios\` into `<data>\system\`. Full screen `--fullscreen`. Downloaded from Ryubing's GitLab (`git.ryujinx.app`, `ryubing/ryujinx`, stable `win_x64.zip`): GitHub's `Ryujinx/Ryujinx` is gone. Firmware per profile for now |
| cemu | **link** (#14, probed): `portable\` → `<data>\portable` (settings, graphic packs, `keys.txt` from `bios\`), plus arg `-m "<data>\mlc01"`: the MLC with the saves, never shared. A `settings.xml` next to the exe (pre-2.0) would win over `portable\`: renamed `.gargosy-off`. Game folders: `<GamePaths><Entry>` in `settings.xml` once Cemu made it. Full screen `-f` (all from `src/config/LaunchSettings.cpp`) Probed 2026-10-13 on Windows 11 (Cemu 2.6): started on a profile without a game and closed; nothing new in `%APPDATA%`, `%LOCALAPPDATA%`, Documents or beside the exe, everything in the profile (`mlc01\sys`, `mlc01\usr\save`). |
| eden | **link** (#12, probed): `user\` → `<data>\user`; `prod.keys`/`title.keys` from `bios\` into `user\keys\`; game folders in `user\config\qt-config.ini` `[UI] Paths\gamedirs` once Eden made its list. Game as a plain argument, full screen `-f` (as in yuzu: Eden's source host isn't reachable from the cloud session, so check both) Probed 2026-10-13 on Windows 11 (Eden v0.2.1, `Eden-Windows-…-amd64-msvc-standard.zip` from `eden-emu/eden`: the `eden-ci/nightly` releases have no files any more): started on a profile without a game and closed; nothing new in `%APPDATA%`, `%LOCALAPPDATA%`, Documents or beside the exe, everything in the profile (`user\config`, `user\nand`, `user\log`). |
| azahar | **link** (#13, probed): `user\` → `<data>\user`; `aes_keys.txt`/`seeddb.bin` from `bios\` into `user\sysdata\`; game folders as Eden. Full screen `-f`, windowed `-w` (`src/citra_qt/citra_qt.cpp`) Probed 2026-10-13 on Windows 11 (Azahar 2126.2): started on a profile without a game and closed; nothing new in `%APPDATA%`, `%LOCALAPPDATA%`, Documents or beside the exe, everything in the profile (`user\config\qt-config.ini`, `user\nand`, `user\log`). |
| melonds | **link** (#15, probed): `portable\` → `<data>\portable`, and in its `melonDS.toml` `[Instance0] SaveFilePath`/`SavestatePath` → `<data>\portable\saves`/`states` (never next to the ROM), `[DS] BIOS9Path`/`BIOS7Path`/`FirmwarePath` for the files in `bios\`. Full screen `-f` (`src/frontend/qt_sdl/Config.cpp`, `CLI.cpp`) Probed 2026-10-13 on Windows 11 (melonDS 1.1): started on a profile without a game and closed; nothing new in `%APPDATA%`, `%LOCALAPPDATA%`, Documents or beside the exe, everything in the profile (`portable\melonDS.toml`, which kept the `[Instance0]` save and state paths; its own sections are `[Emu]`, `[DSi]` …, as the keys Gargosy writes). |
| rpcs3 | **environment** (#10, probed 2026-10-13 with RPCS3 0.0.43): `RPCS3_CONFIG_DIR=<data>\`; nothing then goes beside the exe or into `%APPDATA%`. A `portable\` beside the exe wins over it (probed), so it's renamed `.gargosy-off`. RPCS3 keeps `config.yml`, `games.yml` and `vfs.yml` in `<data>\config\` (a `vfs.yml` at the top is ignored, probed); `$(EmulatorDir)` is `<data>`: `dev_hdd0` (saves, licences, updates, DLC), `dev_flash2/3`, caches per profile. `config\vfs.yml`'s `/dev_flash/` → the shared `emulators\rpcs3-firmware\dev_flash\` (quoted), beside the install so Remove/Import keep it. `GuiConfigs\CurrentSettings.ini` `[main_window] infoBoxEnabledWelcome`/`infoBoxEnabledInstallPUP=false`: no Welcome or "installed" box. Firmware: `--installfw <PUP>` needs the window (`--no-gui` refuses) and asks "Install firmware?": Gargosy presses Yes through UI Automation, waits for the files, closes RPCS3 (~40 s, 186 MB). RPCS3 refuses to run from a temporary folder. Full screen needs `--no-gui` |
| scummvm | **arg** (#11, probed 2026-10-14 with ScummVM 2026.4.0): `--config="<data>\scummvm.ini" --logfile="<data>\scummvm.log"`, then the game's own `--savepath="<data>\saves\<game>"` (its name in `roms\scummvm\`, a zip's without `.zip`: ScummVM names saves by engine, so games are told apart by folder); before launch the ini's `[scummvm] savepath`, `screenshotpath` and `iconspath` are set under `<data>` too. The game: a RomM `.scummvm`/`.svm` file gives its id (`--path=<its folder> <id>`), else `--auto-detect --path=<game folder>` (a folder holding only one folder is gone into). Full screen `-f`, windowed `-F`. Download: ScummVM's own Windows x64 zip (a fixed release in the registry; its GitHub releases have no files). ScummVM still makes three empty folders in `%APPDATA%\ScummVM` at start (`DLCs`, `Icons`, `Saved games`), through Windows' shell folder, not the `APPDATA` variable (probed); nothing is written into them. Saves sync with RomM through `ScummVmSaveStrategy`: the game's folder, its files as one zip (ScummVM's `timestamps` left out) |

## RetroArch saves through sigil (issue #7)

Checked on 2026-10-12 against argosy-sigil v1.0.0 and again on 2027-01-01 against v2.3.0 (#330) (`third_party/argosy-sigil`), built for the tests and called the way Gargosy calls it (`test/unit/sigil_retroarch_test.dart`, real save files, no emulator run). The layout is the game's core without `_libretro`. Units collected by v1.0.0 for every emulator and platform below (and the standalone ones: DuckStation, PCSX2, Dolphin GameCube, PPSSPP, mGBA) restore on v2.3.0 with the same saves (`test/unit/sigil1_units_test.dart`); Dreamcast isn't in that test (no VMU sample here).

| System | Cores tried | Unit (what goes to RomM) | Restore writes | Result |
|---|---|---|---|---|
| Game Boy | `gambatte`, `sameboy`, `mgba`, a core sigil has no row for | `<stem>.srm`, raw | `<stem>.srm` | pass. An RZIP save (`save_file_compression`) gives the same raw unit and hash; restore writes it plain. A zip ROM (`x.zip#Tetris (World).gb`) saves under the member's name |
| Game Boy Color, cart with a clock | `gambatte` | `<stem>.zip` with `save.sram` and `clock.rtc` (sigil's own form) | `<stem>.srm` and `<stem>.rtc` | pass. The clock is read from the ROM's header, so it needs the ROM file |
| N64 | `mupen64plus_next` | `<stem>.zip` with `eeprom`, `pak1`–`pak4`, `sram`, `flash` | `<stem>.srm`, byte for byte | pass |
| PS1 | `pcsx_rearmed` | the game's card `<stem>.srm` | `<stem>.srm` | pass |
| PS2 (LRPS2) | `pcsx2`, root `system\pcsx2\memcards` | an 8 MB card with only this game's saves | shared `Mcd001.ps2`: this game's saves replaced, the other games' left; `pcsx2_shared_memory_cards=disabled`: `<stem>.ps2` | pass, on cards made by Gargosy's card writer, **not yet on a card LRPS2 made** |
| SNES, NES, arcade | `snes9x`, `fceumm`, `fbneo` | — | — | sigil's sync refuses them (`unsupported format`): RetroArch's own strategy keeps them |
| GBA (#330) | any core: `mgba`, `vbam` (default row), `gpsp`, `vba_next` | `<stem>.srm`, the chip at its size (a zip with `clock.rtc` when the emulator kept a clock) | the core's own file | pass. A chip of all 0xFF is no save; a raw `.srm` uploaded before sigil restores |
| Mega Drive, 32X, Master System, Game Gear (#330) | any core (`genesis_plus_gx`, `picodrive`, `gearsystem`, `smsplus`, `blastem`: the default row) | `<stem>.srm` | `<stem>.srm` | pass. A hardware variant's slug (`sega-nomad`) counts as its system |
| DS (#330) | `melondsds` (default row, `.srm`), `melonds` (`.sav`), `desmume` (`.dsv` with its footer) | the raw save, `<stem>.srm` | the core's own file | pass. DeSmuME 2015 has no row and keeps RetroArch's strategy; DSi platforms (`nintendo-dsi*`) keep it too, for DSiWare's title data |
| Saturn, Sega CD (#330) | `mednafen_saturn`, `kronos`, `yabause`, `yabasanshiro`; Sega CD `genesis_plus_gx` | the game's saves from the backup RAM volumes | the game's saves put back beside the others' | wiring checked; the volumes themselves need real files (hand test 193). Genesis Plus GX Wide's Sega CD has no row and keeps RetroArch's strategy. Deleting this PC's save is refused |
| Dreamcast | — | — | — | RetroArch's Flycast core isn't sent to sigil yet; standalone Flycast is |

Standalone emulators through sigil since #330: mGBA for GBA too (`mgba_standalone`, `<stem>.sav` in `saves\`), melonDS (`melonds`, `<stem>.sav` in `portable\saves`), Azahar for 3DS (`azahar`: `sdmc\Nintendo 3DS\<zeros>\<zeros>\title\<high>\<low>\data\` and the title's extdata, the folder from RomM's `save_target` or title id, else the ROM; the `00000001/…` zip Azahar's own strategy uploaded is rooted at `data/` before sigil reads it, `lib/sigil/old_units.dart`; deleting takes only `data\00000001`), and Dolphin for Wii too (`dolphin_standalone`: `Wii\title\<category>\<code>\data\`, the unit a zip of `<code>/data/…`, the shape Dolphin's own strategy uploaded; the category from RomM's `save_target` or the disc's ticket, 00010000 when neither can be read; deleting takes only that `data` folder).

The emulators that keep saves per user of their own go through sigil since #330, each root the folder that holds the emulator's base (`lib/sigil/sigil_emulators.dart`):

| Emulator | sigil layout | Root in the profile | The game's id | Saves from before sigil |
|---|---|---|---|---|
| Eden | `eden` | `user\` (holds `nand\`) | RomM's title id, else Eden's strategy's (the ROM's header, its name) | its `<title>/…` zip: sigil reads it as the account save |
| Ryujinx | `ryujinx` | `.` (holds `bis\`, `system\`) | as Eden | its `<index id>/0/…` zip, taken as `<title>/…` (`old_units.dart`) |
| Cemu | `cemu` | `.` (holds `mlc01\`) | RomM's `save_target` or title id, else the game folder's `meta\meta.xml`, else a `.wua` read by sigil | its zip of all of `00050000\`: the game's own folder, as `<low>/…` |
| RPCS3 | `rpcs3` | `.` (holds `dev_hdd0\`) | RomM's title id (`BLUS31426`), else the game folder's `PARAM.SFO` | its zip of `savedata\<id>*` folders: read as it is |
| Xenia Canary | `xenia_canary` | `.` (holds `content\`, `--content_root`) | RomM's title id (8 hex), else the XEX | its `00000001/…` zip lacks the headers Canary lists a save by: refused |
| xemu | `xemu` | `.` (holds `xbox_hdd.qcow2`) | RomM's title id (8 hex), else the XBE | none (xemu had no save sync); `hdd_path` and `eeprom_path` from `xemu.toml` |

With one emulator user sigil takes it. With several, a sync is refused naming them until the player picks one under Settings → Emulator settings → Emulator users, kept in `profiles\<id>\sigil\<emulator>\user.txt` and passed as sigil's `profile`. Before Cemu or RPCS3 list any user (a new profile's first pull), saves go to the user a new install makes (`80000001`, `00000001`). Deleting this PC's save takes the files sigil read for the game (the user's and the shared save, Xenia's headers too); xemu's is refused (one drive image every game shares).

## Save states (state-sync plan, #58–#66)

Where each emulator writes its states in a profile, and how far each is checked. "Code" means `test/unit/profile_state_dirs_test.dart` checks that the folder the emulator is told to use is the folder the save code reads; "hand" means a state made in one profile came down and resumed in another (`docs/hand-tests.md`).

| Emulator | States in the profile | Told by | Checked |
|---|---|---|---|
| duckstation | `<data>\savestates\<SERIAL>_<N>.sav`, `<SERIAL>_resume.sav` | `[Folders] SaveStates` in the swapped `settings.ini`; `<data>\portable.txt` (seeded) makes the save code read `<data>` before the first run | code (#58); hand: pending |
| pcsx2 | `<data>\PCSX2\sstates\<SERIAL> (<CRC>).<NN>.p2s` | `-datapath <data>` (PCSX2 adds `PCSX2\`) | code (#58); hand: pending |
| ppsspp | `<data>\PSP\PPSSPP_STATE\<DISC_ID>_<DISC_VERSION>_<slot>.ppst` (slot from 0) and `<same>.jpg`; `.undo.ppst`, `.name.txt`, `load_undo.ppst` never synced | `installed.txt` beside the exe names `<data>` as the memory stick. Resume: `--state=<file>` (in PPSSPPWindows64.exe 1.20.4). Header: `Revision`, `Compress`, two sizes, `GitVersion[32]` (`Core/SaveState.cpp`, `Common/Serialize/Serializer.h`) | code (#59); hand: pending |
| dolphin | `<data>\StateSaves\<GameID>.s01`–`.s10` (`GZLE01`: the disc id and maker code); `lastState.sav`, `undo.dtm` and `.dtm` movies never synced | `--user=<data>`. Resume: `--save_state=<file>`, put before `-b -e` (`-e` takes the game as its value). Header: `game_id[6]`, `lzo_size`, `time`, then `0xBAADBABE + STATE_VERSION` and the build string (`Dolphin 2609a`; `Source/Core/Core/State.h`). The exe has no file version, so the "another build" check stays unknown | code (#60); hand: pending |
| mgba | `<data>\states\<ROM stem>.ss<N>` (slots 1–9, 0 its own); a PNG with the state in a `gbAs` chunk (its own screenshot), or the raw state (`0x01000000`/`0x00400000` + version) | `-C savestatePath=<data>\states`. Resume: `-t <file>` (`src/feature/commandline.c`). No build recorded | code (#61); hand: pending |
| mame | `<data>\sta\<driver>\<name>.sta` (`<name>`: the key pressed at Save State, `auto` with `-autosave`); starts `MAMESAVE`, format 2, no build | `-state_directory <data>\sta`. Resume: `-state <full path>` (`src/emu/machine.cpp`, `compose_saveload_filename`, takes an absolute path as it is). States only: `MameSaveStrategy` is registered for states (`SaveSyncService.stateStrategyForGame`), MAME's saves aren't synced | code (#62); hand: pending |
| flycast | `<data>\states\<content stem>.state` (slot 0) and `<stem>_<N>.state` (1–99); `.state.net`/`.state.tmp` never synced; header `FLYSAVE1`, creation time, format version, PNG size, then the PNG (`core/nullDC.cpp`) | `-config config:Dreamcast.SavestatePath=<data>\states`. Resume: no option to load a file, so `-config config:Dreamcast.AutoLoadState=yes,config:Dreamcast.SavestateSlot=<N>` for that launch (`core/emulator.cpp`, transient). States only: `FlycastSaveStrategy` is registered for states; saves stay with sigil | code (#63); hand: pending |
| azahar | `<data>\user\states\<program id, 16 upper hex>.<NN>.cst` (slots 0 Quick Save to 11); `.movie….cst` never synced; 256-byte header `CST` 0x1B, program id, revision, time, build name and version (`src/core/savestate.cpp`) | through the `user\` link (#13). **No Resume**: Azahar has no option to load a state at start (`src/citra_qt/citra_qt.cpp`); a state that came down is loaded from its menu | code (#64); hand: pending |
| melonds | `<data>\portable\states\<ROM stem>.ml<N>` (slots 1–8); header `MELN`, version major/minor (`src/Savestate.cpp`) | `[Instance0] SavestatePath` in the profile's `melonDS.toml` (#15). **No Resume**: its command line has only `-b`, `-f`, `-a`, `-A` (`src/frontend/qt_sdl/CLI.cpp`); a state that came down is loaded from its menu | code (#65); hand: pending |
| ares | `<data>\saves\<system>\<ROM stem>.bs<N>` (slots 1–9), beside the game's saves; `.bsu`/`.blu` (undo) never synced; no header Gargosy reads (`desktop-ui/program/states.cpp`) | `--setting Paths/Saves=<data>\saves\`. Resume: `--save-state <slot>` (1–9, `desktop-ui/desktop-ui.cpp`), after `--system`: `AresStrategy` overrides the `…ExtraArgs` launches | code (#66); hand: pending |
| retroarch | `<data>\states\<core folder>\<content>.state<N>` | `savestate_directory`; `sort_savestates_enable = "true"` and `sort_savestates_by_content_enable = "false"` written when the profile's cfg has none (a choice already there stays) | code (#58); hand: pending |

On close, three of them keep a state of where the game was (#141 follow-up): RetroArch `savestate_auto_save = "true"` (the auto slot, `<content>.state.auto`), DuckStation `[Main] SaveStateOnExit = true` (`<SERIAL>_resume.sav`), PCSX2 `[EmuCore] SaveStateOnShutdown = true` (`<SERIAL> (<CRC>).resume.p2s`). Flycast's `Dreamcast.AutoSaveState` is left off: it writes into the current slot (0), over a state the player saved there. Dolphin, PPSSPP, mGBA, ares, melonDS and Azahar have no such setting; MAME's `-autosave` also loads it at every start.

## Screenshots (#233)

Where each emulator writes the screenshots taken in a game, in a profile (`EmulatorLayout.screenshots`). After the game, the images written there during the session go to RomM (`play/screenshot_uploads.dart`). `test/unit/screenshot_uploads_test.dart` checks the folder each is told to use.

| Emulator | Screenshots in the profile | Told by |
|---|---|---|
| retroarch | `<data>\screenshots\` | `screenshot_directory`, `screenshots_in_content_dir = "false"` (its default is the exe's folder, shared) |
| dolphin | `<data>\ScreenShots\<GameID>\` | `--user=<data>` |
| pcsx2 | `<data>\PCSX2\snaps\` | `[Folders] Snapshots` in `PCSX2.ini` |
| duckstation | `<data>\screenshots\` | `[Folders] Screenshots` in the swapped `settings.ini` |
| ppsspp | `<data>\PSP\SCREENSHOT\` | `installed.txt` (the memory stick) |
| mgba | `<data>\screenshots\` | `-C screenshotPath=` (its default is beside the ROM, in `roms\`) |
| mame | `<data>\snap\<driver>\` | `-snapshot_directory` |
| scummvm | `<data>\screenshots\` | `[scummvm] screenshotpath` |
| ares | `<data>\screenshots\<system>\` | `--setting Paths/Screenshots=` (its default is beside the ROM, in `roms\`; `desktop-ui/program/utility.cpp`, `Emulator::locate`) |
| xemu | `<data>\screenshots\` | `[general] screenshot_dir` in the profile's `xemu.toml` (its default is its working folder; the folder is made first, since xemu doesn't make it; `ui/xui/gl-helpers.cc`) |
| cemu | `<data>\portable\screenshots\` | `portable\` (the link) is Cemu's user data folder (`ActiveSettings::GetUserDataPath("screenshots")`, `gui/wxgui/input/HotkeySettings.cpp`). Only with Save screenshot on, its default; off, a screenshot goes to the clipboard only |
| eden | `<data>\user\screenshots\` | `user\` (the link) is its default; `[Screenshots] screenshot_path` in `user\config\qt-config.ini` pinned there once Eden has made that file, so a path it saved before can't win (`frontend_common/config.cpp`; a path that isn't a folder is ignored, so the folder is made first) |
| azahar | `<data>\user\screenshots\` | `[UI] Paths\screenshotPath` (and `Paths\screenshotPath\default=false`) in `user\config\qt-config.ini`, from the first launch: Azahar's default is empty, and with it a screenshot goes to the drive's root (`citra_qt.cpp`, `OnCaptureScreenshot`) |
| rpcs3 | `<data>\screenshots\<title id>\` | `RPCS3_CONFIG_DIR` (`fs::get_config_dir() + "screenshots/"`, `rpcs3qt/gs_frame.cpp`) |
| ryujinx | `<data>\screenshots\` | `-r <data>` (`AppDataManager.BaseDirPath`, `Systems/AppHost.cs`) |

The last seven rows were read from each emulator's source on 2026-11-22 (Eden's on `git.eden-emu.dev`, Ryujinx's on `git.ryujinx.app`, the others' on GitHub), not probed yet: `docs/hand-tests.md` has a test for each.

Not looked through:

- **Flycast**: on Windows it writes to Windows' own Screenshots folder (`SHGetKnownFolderPath(FOLDERID_Screenshots)`, else Pictures; `core/oslib/oslib.cpp`), with no setting or argument to move it. That folder is outside Gargosy and shared by every profile (and by Windows' own Win+PrtScn), so nothing there is sent.
- **melonDS**: it has no screenshot command (nothing in its `src/`).
- **Xenia Canary**: it writes to `screenshots\<title id>\` beside its exe (`GetExecutableFolder()`, `src/xenia/app/emulator_window.cc`), with no setting. Pointing that at the profile needs a folder link, which would make Xenia refuse to start on a FAT32/exFAT drive, where it starts today: left for a change of its own.

## Controller layout (#246)

Settings → Controller → Controller layout, the profile's own (`prefs.json` key `controller.layout`, `PadLayout` in `lib/emulators/pad_layout.dart`). Written at launch into the profile's input settings, player 1, the first controller, by position:

- **Standard where nothing is set up** (the default): Standard, only when player 1 has no controller binding yet (a new profile, an emulator never set up). A mapping made by hand stays.
- **Standard** / **Nintendo-style** (the bottom and right face buttons swapped, and the left and top): written at every launch.
- **Each emulator's own**: nothing is written; what was written before stays.

| Emulator | File | Keys | "Mapped" means |
| --- | --- | --- | --- |
| PCSX2 | `PCSX2\inis\PCSX2.ini` | `[Pad1]` as PCSX2's automatic mapping writes it: `SDL-0/FaceSouth` …, sticks, triggers, motors; `Type = DualShock2` when missing | a `[Pad1]` key on a controller (`SDL-`, `XInput-`, `DInput-`) |
| DuckStation | `settings.ini` (swapped in) | `[Pad1]` with SDL's names: `SDL-0/A` …; the pad's `Type` stays | the same |
| Dolphin | `Config\GCPadNew.ini` | `[GCPad1]` on `XInput/0/Gamepad` (any Xbox-type pad): `Button A` …, `Shoulder R` as Z | a `Device` that isn't the keyboard (Dolphin's default) |
| RetroArch | `retroarch.cfg` | nothing for Standard where nothing is set up: its own controller profiles (`autoconfig\`) map every known pad. Nintendo-style writes `input_player1_{b,a,y,x}_btn` over them and `input_joypad_driver = "sdl2"` (SDL numbers every pad's face buttons alike; XInput's driver doesn't for other pads); Standard, or the default over Gargosy's swap, puts them back to `nul` | Gargosy's swap |

What Gargosy wrote itself (exactly Standard's or Nintendo-style's values) never counts as mapped, so going back to the default puts Standard back; one key changed by hand makes it the player's. A keyboard-only player 1 counts as unmapped (PCSX2's and Dolphin's own defaults are the keyboard): someone who plays on the keyboard picks Each emulator's own. Dolphin is written only for an Xbox-type pad (`XInput/0/Gamepad`); another pad is mapped in Dolphin once, and that stays.

Not yet: Wii remotes in Dolphin, and every other emulator (they keep their own settings; the play screen says so). One PR each, added to this table.

## Templates (#301)

Settings → Emulators → New profiles → Use this profile's copies the profile's settings for one emulator into `userdata\templates\<emu>\` (`EmulatorTemplates`, `lib/emulators/emulator_templates.dart`); `ProfileStore.create` copies that into every profile made after. Forget removes it. Only these, relative to the profile's `emulators\<emu>\` (`templateSettings`):

| Emulator | Settings copied |
| --- | --- |
| RetroArch | `retroarch.cfg`, `config\` (core options, overrides, remaps) |
| PCSX2 | `PCSX2\inis\`, `PCSX2\inputprofiles\`, `PCSX2\gamesettings\` |
| DuckStation | `settings.ini`, `gamesettings\`, `inputprofiles\` |
| Dolphin | `Config\`, `GameSettings\` |
| PPSSPP | `PSP\SYSTEM\ppsspp.ini`, `PSP\SYSTEM\controls.ini` |
| mGBA | `config.ini`, `qt.ini` |
| Flycast | `emu.cfg` |
| MAME | `mame.ini`, `ui.ini`, `ini\`, `cfg\` |
| ares | `settings.bml` |
| Xenia Canary | `storage\xenia-canary.config.toml` |
| xemu | `xemu.toml` |
| ScummVM | `scummvm.ini` |
| Cemu | `portable\settings.xml`, `portable\controllerProfiles\` |
| Eden, Azahar | `user\config\` |
| melonDS | `portable\melonDS.toml` |
| RPCS3 | `config\config.yml`, `config\input_configs\`, `config\custom_configs\` |
| Ryujinx | `Config.json` |

Never copied: saves, states, memory cards, NAND, caches, logs, keys, and the files that hold only a sign-in (`secrets.ini`, `rpcn.yml`, `ppsspp_retroachievements.dat`). In what is copied, every key whose name ends in token, password, username, stream key, API key or secret (or is a login time) is emptied (`withoutSignIns`; ini, cfg, TOML, YAML and JSON lines, in UTF-8 or else read as Latin-1 so Windows' code page keeps its bytes; Cemu's `settings.xml` holds no sign-in): RetroArch's `cheevos_*`, `*_stream_key` and the `webdav_*`/`netplay_*` passwords (with `cheevos_enable` off until the new profile's own login turns it on at launch), PCSX2's and DuckStation's achievements user and login time, Dolphin's `ApiToken`, PPSSPP's `AchievementsUserName`, Eden's and Azahar's web service login.

Paths into the profile the template came from are kept as markers (`{{gargosy:profile}}`, and a form for `/` and for doubled `\\`, as the file wrote them; `lib/profiles/template_paths.dart`) and become the new profile's folder when it's copied, so its emulator never writes into the other profile. Something in `userdata\templates\<emu>\` that Gargosy didn't make (a folder an install had in the way, `folder_link.dart`) is moved to `userdata\app\set-aside\` before a template replaces it, never deleted, and Forget leaves it; a new profile gets such a folder copied as it is, never read for markers. A template replaced is kept aside (`.<emu>.old`) until the new one is in place. The card lists an emulator removed since while it has a template, so it can still be forgotten. A template's mapping is kept by the controller layout's default, which only fills in where nothing is mapped (#246).

## Not supported in v1

None so far. Every installed emulator passed with one of the two mechanisms.

## Notes for milestone C

- **Settings that stay shared.** Three emulators keep their settings next to the exe whatever we do: DuckStation (`settings.ini`), mGBA (`config.ini`, `qt.ini`) and Flycast (`emu.cfg`). Their saves are per profile, their settings are not. To meet spec B (settings per profile), Gargosy must copy the profile's settings file into place before launch and back afterwards. This is safe because only one emulator runs at a time. If Gargosy crashes, the file is copied back at the next start. Copying is for settings files only, never saves.
- **Installs Gargosy makes:**
  - PCSX2 without `portable.txt` / `portable.ini`.
  - PPSSPP without a `memstick\` folder.
  - Dolphin may keep `portable.txt`, because `--user` wins.
- **First-run wizards and dialogs** may open on a fresh profile. PCSX2 and DuckStation have setup wizards. The profile templates (`userdata\templates\<emu>\`) should be made with the wizard already done.
- **BIOS.** Point each profile's BIOS or firmware key at the shared `bios\`. The keys: PCSX2 `[Folders] Bios`, DuckStation `[BIOS] SearchDirectory`, RetroArch `system_directory` (or a `system` folder), ares `Paths/Firmware`, xemu `[sys.files] bootrom_path` / `flashrom_path`.
- **Leftovers in the shared install folder:** ares writes `hiro\windows.bml`. It's harmless, but `PathGuard` must allow writes inside `emulators\` (it does).
