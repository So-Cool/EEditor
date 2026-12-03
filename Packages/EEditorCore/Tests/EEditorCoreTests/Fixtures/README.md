# Test fixtures

## Real game saves (`./Saves/`)

The `Saves` directory holds real game saves made specifically for this project
to facilitate testing, especially the round-trip regression suite
(never edit these files in place;
tests copy a save to a temporary directory first).
The directory structure is `Saves/<game>/<scenario>/`, with each `<scenario>`
captured by its `BALDUR.gam`, `BALDUR.SAV`, portrait and screenshot files
(`<game>` selects the appropriate game installation location in testing).

| `<game>` | Game                                     | Install env var     |
|----------|------------------------------------------|---------------------|
| `bgee`   | Baldur's Gate                            | `EEDITOR_BGEE_DIR`  |
| `sod`    | Siege of Dragonspear (BG campaign `SOD`) | `EEDITOR_BGEE_DIR`  |
| `bg2ee`  | Baldur's Gate II                         | `EEDITOR_BG2EE_DIR` |
| `iwdee`  | Icewind Dale                             | `EEDITOR_IWDEE_DIR` |
| `pstee`  | Planescape: Torment (campaign `PST`)     | `EEDITOR_PSTEE_DIR` |

To load a save in-game, copy the folder into the game's `save/` (or `sodsave/`)
directory and renamed it to the original folder name
(the engine expects `NNNNNNNNN-Name`).
To add a save, put it under the right game folder with a descriptive scenario
name, add a row below and add a case to `Support/Fixtures.swift`.

| Fixture | GAM | Party | What it covers | Original folder |
|---------|-----|-------|----------------|-----------------|
| `bgee/fighter-mage-thief-multiclass` | V2.0 | 1 | BG, protagonist fighter/mage/thief (1/1/1) | `000000027-bg ee w-m-t` |
| `bgee/imoen-dual-class` | V2.0 | 2 | BG, Imoen dual-classed thief→mage (CRE flag "was thief") | `000000028-bg ee imoen dual` |
| `sod/full-party` | V2.0 | 6 | BG SoD campaign, six party members including Jaheira (fighter/druid multiclass) | `000000027-new sod game` |
| `sod/key-ring` | V2.0 | 6 | BG SoD campaign, two keys on the key ring (`BDKEYR.sto` in the SAV) | `000000028-keys on the ring` |
| `bg2ee/soa-mage-familiar` | V2.0 | 2 | BGII, mage protagonist with a summoned familiar (familiar info block; familiar extra offset `0xFFFFFFFF`) | `000000027-bg 2 ee familial` |
| `bg2ee/soa-high-level-abilities` | V2.0 | 2 | BGII, kensai dual-classed to thief (class FIGHTER_THIEF, kit KENSAI, fighter 7 / thief 41) with every thief HLA: 18 opcode 313 HLA records including passive *use any item* (`AP_SPCL915`, opcode 302); XP 4,294,967,295 (raised in an editor, kept by the game) | `000000028-high level abilities` |
| `bg2ee/soa-voice-notes` | V2.0 | 2 | BGII, protagonist with the `MALE1` voice (GAM 0x158; CRE sound slots = CHARSND.2DA's MALE1 column); three custom map notes in `DEFAULT.TOH`, stored out of strref order (3000001, 3000002, 3000000) | `000000029-voice` |
| `bg2ee/tob-sorcerer-sequencers` | V2.1 | 1 | BGII ToB campaign, level 16 sorcerer with *sequencer* and *contingency* spells in the spellbook (known and memorised, none currently cast) | `000000030-bg2 ee tob sorcerer cont seq` |
| `bg2ee/tob-sorcerer-sequencers-cast` | V2.1 | 1 | Same sorcerer with a *spell sequencer* (`SPWI710`: opcode 256 storing SPWI102, SPWI101, SPWI113) and a *contingency* (`SPWI617`: opcode 232 storing SPWI114, condition 3) cast and active; 25 spent memorised slots | `000000031-bg 2 ee tob sequencer contingency active` |
| `bg2ee/tob-containers` | V2.1 | 1 | BGII ToB campaign, containers edited in game: the SAV holds game-written stores for the gem bag (`BAG02`, 3 items), scroll case (`BAG03`, 2), ammo belt (`BAG05`, 3 with stock counts 40), potion case (`BAG06`, stock 15/2/5) and *bag of holding* (`BAG29`, 21 items including a 50-charge wand and 40 bullet pieces) | `000000032-containers` |
| `bg2ee/tob-slept` | V2.1 | 1 | The `tob-containers` sorcerer after resting with a *ring of acuity* (+2/+1/+1 wizard slots at levels 2–4): 8 copies of each level-2 spell and 7 at levels 3–4, all ready, stored slots still 6 | `000000033-slept` |
| `iwdee/premade-party` | V2.0 | 6 | IWD, premade party, kits and multiclasses | `000000024-default` |
| `pstee/new-game` | V2.0 | 2 | PST, start (The Nameless One + Morte) | `000000012-default` |
