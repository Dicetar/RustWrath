# Alchemy effect ideas from manga and anime

Research pass for experimental alchemy: unusual, rule-based and conditional STATES on a unit or a small area,
drawn from manga and anime power systems, mostly the less famous ones. Delivery (drink, splash, smoke, trap, oil,
salve, elixir) is left open. Every description is our own paraphrase. The "Inspired by" column only says where
the idea came from; none of these copy the source mechanic one to one.

Feasibility tags: `aura` = a stock 3.3.5a aura or spell effect (or a short chain of them) can carry it;
`lua` = needs ALE/Eluna server scripting (timers, damage/heal/kill/move/cast/chat/emote hooks, helper creatures,
teleports, phasing); `client` = needs the custom client (screen, HUD, camera, input, nameplates, audio).
Several ideas list more than one tag; the first tag is the main piece of work.

| Effect (our own name) | What it does (one sentence, the state) | Inspired by (title, character/ability) | Helpful / Harmful / Both | Ward form (or —) | Feasible as | Element hints |
|---|---|---|---|---|---|---|
| Folded in Fear | The first time the target shows a "tell" (drops below 30% health, turns to flee, or pops a defensive cooldown) it is folded into a paper slip: banished for a few seconds, unable to act and untouchable. | JoJo Pt 4, Enigma (Terunosuke Miyamoto) | Harmful | Poker Face: the bearer's tells are hidden, so fear-, execute- and low-health-triggered effects ignore it | lua, aura (banish) | Mind, Shadow |
| Back Rider | A tiny whispering parasite clings to the target's back: anyone who stands behind the target deals bonus damage, and the target gets false "tips" in its chat. | JoJo Pt 4, Cheap Trick | Harmful | Watched Back: hits from behind the bearer are treated as frontal (can be parried and blocked) | lua, client | Shadow, Mind |
| The Collector | The target is bound to a wager announced on application (for example "you land the next 3 hits"); if it loses, a collector spirit strips a buff, a consumable charge or coin. | JoJo Pt 6, Marilyn Manson | Both | House Edge: the bearer wins every tie and draw on its wagers | lua | Mind, Fortune (new) |
| Three-Thought Limit | The target can hold only three active effects at once; each new one pushes the oldest out, good or bad. | JoJo Pt 6, Jail House Lock (Miuccia Miuller) | Harmful | Unforgetting: the bearer's effects cannot be removed by dispels or by being pushed out | lua | Mind |
| Living Sound-Word | A comic sound-word is stamped on the target and becomes literally true: "BOING" bounces every melee attacker back, "SIZZLE" burns whoever touches it, "HUSH" muffles its footsteps. | JoJo Pt 4, Echoes Act 2 (Koichi) | Both | — (each word is its own effect; harmful words pick the enemy as the stamp) | aura, client (floating word) | Motion, Storm, Sound (new) |
| Downhill Rot | Mold spreads on the target whenever it moves to lower ground, dealing decay damage scaled to the height lost; climbing is safe. | JoJo Pt 5, Green Day (Cioccolata) | Harmful | Downhill Bloom: descending heals the bearer instead | lua (height tracking) | Decay, Earth |
| Shadow Toll | The target is safe in light but takes heavy shadow damage every second it stands in shade, indoors, or out at night. | JoJo Pt 5, Black Sabbath (Polpo) | Harmful | Shade Cloak: the bearer gains a shield that only works while in shadow | lua | Shadow, Light |
| Stillness Armor | While the bearer neither moves nor acts it cannot be harmed at all; the moment it moves, the protection drops. | JoJo Pt 7, 20th Century Boy (Magent Magent) | Helpful | Statue Fault (harmful): the target takes double damage whenever it is standing still | aura, lua | Earth |
| Six-Second Snapback | Once during the effect, the bearer can snap its position and health back to what they were six seconds ago. | JoJo Pt 7, Mandom (Ringo Roadagain) | Helpful | Snap the Hunters: the nearest enemy is snapped back six seconds instead of the bearer | lua | Motion, Time (new) |
| Spend Before Sunset | The bearer gets a big windfall (extra resource or charges) that must be fully spent before the effect ends, or it is rooted and drained as payment. | JoJo Pt 7, Sugar Mountain's spring | Both | — | lua | Life, Earth |
| Haunting Guilt | The target is haunted by the creatures it killed in the last few minutes: their pale copies rise and hound it until the effect ends. | JoJo Pt 7, Civil War (Axl RO) | Harmful | Grave Wall: the bearer's recent kills rise as a screen that soaks hits meant for it | lua (helper spawns) | Shadow, Mind |
| Pursuer's Calamity | Anyone who moves toward the bearer with hostile intent suffers small calamities: trips, falling debris, spells veering off. | JoJo Pt 8, Wonder of U (Toru) | Helpful | Chaser's Curse (harmful): the target suffers those calamities whenever it chases anything | lua | Fortune (new), Earth |
| Broken Rule, Lost Word | The target is given one random rule ("do not jump", "do not cast fire"); each time it breaks it, one random spell of its own is locked for a while. | JoJo Pt 8, California King Bed (Yotsuyu Yagiyama) | Harmful | Sealed Book: the bearer's spells cannot be locked or interrupted-locked | lua, aura (school lock) | Mind |
| Scent Trail | The target leaves glowing scent prints that hunters can follow even through stealth, and the trail stays after it leaves. | JoJo Pt 8, King Nothing (scent-tracking Stand) | Harmful | False Trail: the bearer leaves a decoy trail leading away from it | lua, client | Life |
| Highway Hunter | A phantom chases the target at a fixed speed and drains its health while touching it; the only escape is to keep outrunning it. | JoJo Pt 4, Highway Star (Yuya Fungami) | Harmful | Hound for Hire: the phantom chases whoever last hit the bearer | lua (helper creature) | Motion, Life |
| Shrinking Years | While standing in the brew's shadow-pool, the target loses effective level and size each second, as if growing younger. | JoJo Pt 3, Sethan (Alessi) | Harmful | Rewound Wounds: the bearer's debuff durations tick backwards toward zero twice as fast | aura (scale, stats), lua | Shadow, Time (new) |
| Written Fate | On application, a floating line announces one event that will happen in the next 15 seconds ("your next hit crits", "you will fall"), and the server makes it come true. | JoJo Pt 3, Tohth (Boingo's comic book) | Both | — | lua, client | Mind, Fortune (new) |
| Creeping Magnetism | The target grows steadily more magnetic: thrown weapons swerve into it and plate-wearing enemies are dragged toward it. | JoJo Pt 3, Bastet (Mariah) | Harmful | Repulsion: ranged physical attacks bend away from the bearer | aura (deflect), lua (pull) | Storm, Earth |
| Sticker Twin | The target is split into two half-strength copies; when the effect ends they slam back together and the merge deals damage equal to the weaker copy's missing health. | JoJo Pt 6, Kiss (Ermes Costello) | Both | — | lua (clone spawn) | Motion |
| Rain Stair | While it rains, the bearer can climb on falling drops as if they were steps, and drops around it hang in the air as cutting hazards for others. | JoJo Pt 7, Catch the Rainbow (Blackmore) | Both | — | aura (hover), lua (weather check) | Storm, Cold |
| Unzipped | The target's body comes apart into zipped segments on a line: attacks pass through the gaps (big dodge) but it cannot cast. | JoJo Pt 7, Oh! Lonesome Me (Mountain Tim) | Both | — | aura (dodge, silence) | Motion |
| Pocket Cheerleader | A tiny voice narrates hints: it calls out the nearest hazard and which enemy is about to attack, and grants a small luck boost while it talks. | JoJo Pt 7, Hey Ya! (Pocoloco) | Helpful | Heckler (harmful): the voice lies to the target about hazards and threats | client, lua | Mind, Light |
| Fastest Thing Dies | An apparition in the area always chases whatever is moving fastest, bearer included, so standing still is the only safe move. | JoJo Pt 5, Notorious B.I.G (Carne) | Harmful | Leashed Hunter: the apparition only chases the fastest enemy of the bearer | lua | Motion, Shadow |
| Mirror Keep | The bearer slips into a mirror layer that only the people and items it chooses can enter; enemies dragged in arrive unarmed. | JoJo Pt 5, Man in the Mirror (Illuso) | Both | — | aura (phase), lua | Light, Shadow |
| Quarrel Puddle | Units standing in the splash turn hostile to everyone near them and see each other's weak spots glowing. | JoJo Pt 6, Survivor | Harmful | Truce Pool: allies standing in it cannot hurt each other by any means | aura (force reaction), lua | Mind, Water (new) |
| Gravity Turned Out | Gravity around the bearer points away from it, so nearby units slide outward and anything it strikes bleeds as if turned inside out. | JoJo Pt 6, C-Moon (Pucci) | Both | — | lua (knockback), client | Earth, Motion |
| Retrace Ghost | A ghost of the target replays its path from ten seconds ago, so hunters can follow it to a stealthed or fled target. | JoJo Pt 5, Moody Blues (Abbacchio) | Harmful | Decoy Ghost: the bearer's ghost runs a false path instead | lua | Mind, Shadow |
| Storybook Roles | Everyone in the cloud is cast as a fairy-tale role (Wolf, Hunter, Grandmother) and gains power only while acting out that role. | JoJo Pt 6, Bohemian Rhapsody (Ungalo) | Both | — | lua, client | Mind |
| Rubber Ground | Ground and walls in the area turn soft and springy: falls deal no damage but every knockback is doubled. | JoJo Pt 5, Spice Girl (Trish) | Both | — | aura (slow fall), lua | Earth, Motion |
| Earth Swim | The bearer can sink into soil and swim through it, untargetable while under, but if it stops moving it starts to suffocate. | JoJo Pt 5, Oasis (Secco) | Helpful | — | aura (untargetable), client (sink visual) | Earth |
| Margin Note | One line is "written" into the target: it cannot attack the person who applied the effect. | JoJo Pt 4, Heaven's Door (Rohan) | Harmful | Locked Pages: the bearer cannot be charmed, commanded or pacified | lua, aura (pacify) | Mind |
| Compound Interest | Damage the target takes is not dealt yet but recorded as a debt that grows every 10 seconds; when the effect ends or the debt passes its health, it is paid all at once. | Hunter x Hunter, Hakoware (Knuckle) | Harmful | Payment Plan: damage to the bearer is deferred and spread over time, with no interest | lua | Mind, Debt (new) |
| Chain Vow | The target is bound to a single vow (do not cast fire, do not attack the brewer); breaking it deals a crushing blow to its heart. | Hunter x Hunter, Judgment Chain (Kurapika) | Harmful | Self-Vow: the bearer picks its own restriction and gains power while it keeps it | lua | Mind |
| Answer Missile | The target is asked a yes/no question about its intent (fight or flee?); each action that contradicts its answer grows a missile that then strikes it. | Hunter x Hunter, Missile Man (Welfin) | Harmful | — | lua, client (prompt) | Mind |
| Countdown Bomb | A ticking bomb sits on the target; it can only be defused by touching the brewer and saying the right word, otherwise it explodes at zero. | Hunter x Hunter, Countdown (Genthru) | Harmful | Fuse Tamer: the bearer's own timed effects can be set off early on command | lua | Heat |
| Clap Swap | Two marked units trade places every time the bearer claps (emote), friend or foe. | Hunter x Hunter, Gorillas (Goreinu); Jujutsu Kaisen, Boogie Woogie (Todo) | Both | — | lua (emote hook, teleport) | Motion |
| Slot Weapon | Each time the bearer enters combat, a slot machine picks one of nine random bonuses, and it cannot re-roll until that bonus has been used. | Hunter x Hunter, Crazy Slots (Kite) | Both | — | lua | Fortune (new) |
| Wind-Up Punch | Every full turn the bearer spins in place stores extra damage for its next hit. | Hunter x Hunter, Ripper Cyclotron (Phinks) | Helpful | — | lua (facing tracking) | Motion |
| Pain Sun | Damage the bearer takes is stored; at the end it rises as a small sun and burns everything around equal to the pain stored. | Hunter x Hunter, Pain Packer (Feitan) | Helpful | — | lua | Heat |
| Riddle Prophecy | The bearer receives a four-line riddle about its next minute; acting on the riddle's advice gives a buff, ignoring it does nothing. | Hunter x Hunter, Lovely Ghostwriter (Neon) | Helpful | — | client, lua | Mind |
| Ninth Life | If the bearer is killed, its killer is struck down by the same amount and the bearer gets back up with a sliver of health. | Hunter x Hunter, Cat's Life (Camilla) | Helpful | — | lua | Life, Shadow |
| Curse Eater | A small spirit eats every harmful effect placed on the bearer and grows; once it is too full it turns on the bearer. | Hunter x Hunter, exorcist beast (Abengane) | Both | — | lua (helper) | Shadow, Life |
| Bungee Tether | The target is tied to a point (or a unit) by elastic: moving past a set range snaps it back. | Hunter x Hunter, Bungee Gum (Hisoka) | Harmful | Slingshot: the bearer is the anchor and can pull a tethered ally to it | lua | Motion |
| Counterfeit | Loot and items the target picks up during the effect are fakes that vanish after a minute. | Hunter x Hunter, Greed Island "Fake" spell card | Harmful | Appraiser's Eye: the bearer sees through disguises and fake objects | lua | Mind |
| Jackpot Roll | Every hit the bearer lands rolls a slot; on a jackpot it gets about four minutes of near-undying regeneration. | Jujutsu Kaisen, Idle Death Gamble (Hakari) | Helpful | — | lua | Fortune (new), Life |
| Courtroom | The target is put on trial for a recent "crime" (killed a neutral, looted a corpse); guilty means one ability is confiscated, a repeat offence summons an executioner's blade. | Jujutsu Kaisen, Deadly Sentencing domain (Higuruma) | Harmful | Acquittal: the bearer is immune to confiscation and lock-out effects | lua | Mind, Light |
| Constellation Order | Marked units are tagged with stars; each can only approach or hit the next star in the sequence, and trying the wrong one pushes it away. | Jujutsu Kaisen, Love Rendezvous (Kirara) | Harmful | — | lua, client (star marks) | Light, Mind |
| Comic Relief | While the bearer keeps doing joke emotes, damage it takes becomes harmless slapstick; stopping ends the effect. | Jujutsu Kaisen, Comedian (Takaba) | Helpful | — | lua (emote hook) | Mind |
| Frame Rule | The target must keep moving in the direction it had at each frame tick; turning mid-frame freezes it in a pane for a second. | Jujutsu Kaisen, Projection Sorcery (Naoya Zenin) | Harmful | Animator: the bearer's own movement gets a short dash at every frame tick | lua | Motion |
| Overtime | The effect is weak at first but surges to full strength after the bearer has been fighting for a minute, or after server dusk. | Jujutsu Kaisen, Overtime (Nanami) | Helpful | — | lua | Time (new) |
| Simple Circle | A small circle around the bearer automatically counters the first thing that enters it each few seconds. | Jujutsu Kaisen, Simple Domain | Helpful | — | lua | Motion |
| Spoken Command | Words the bearer says in chat ("stop", "sleep", "run") act on enemies in range, but each command costs the bearer health from a hurt throat. | Jujutsu Kaisen, Cursed Speech (Inumaki) | Helpful | — | lua (chat hook) | Mind, Sound (new) |
| Shape Warp | The target's body is kneaded into a random shape with shuffled stats until the effect ends. | Jujutsu Kaisen, Idle Transfiguration (Mahito) | Harmful | Fixed Soul: the bearer cannot be transformed or polymorphed | aura (transform) | Life, Decay |
| Banked Miracles | Small lucky moments (dodges, crits) are saved; at low health they cash out into one guaranteed survival. | Jujutsu Kaisen, Haruta Shigemo | Helpful | — | lua | Fortune (new) |
| Receipt Rerun | Each consumable the bearer uses is kept as a receipt and can be conjured once more before the effect ends. | Jujutsu Kaisen, Contractual Re-creation (Reggie Star) | Helpful | — | lua | Mind |
| Restriction Trade | The bearer cannot cast any spell but gets huge physical stats and senses in exchange. | Jujutsu Kaisen, Heavenly Restriction (Toji, Maki) | Both | Spirit Trade: the reverse, no weapon attacks, much stronger spells | aura | Life |
| Scale of Obedience | The bearer and target are weighed; whichever has more remaining mana takes control of the other for a few seconds. | Frieren, Scales of Obedience (Aura) | Both | — | lua, aura (possess) | Mind |
| Gilded Curse | The target slowly turns to gold from the feet up: slow, then rooted, then a statue; if killed while gilded it drops coin. | Frieren, Diagolze (Macht) | Harmful | Gilded Skin: the bearer's skin hardens to gold, armor up, speed down | aura, lua | Earth, Metal (new) |
| Imagined Cut | The bearer's attacks ignore armor against any creature type it has already killed during the effect. | Frieren, cutting magic (Übel) | Helpful | — | lua | Mind |
| Soured Tongue | All food and drink the target consumes is soured: buffs from them flip to their opposite stat. | Frieren, the "make sweet grapes a little sour" spell | Harmful | Sweetened: the bearer's food and drink buffs are stronger | lua | Decay |
| Patient Chill | The area cools so slowly that it is harmless at first, but each minute a unit stays, its frost stacks double. | Frieren, the very slow shaved-ice spell | Both | — | lua | Cold |
| Statue Polish | Strips every rust, rot and disease effect off the bearer and polishes its armor so the first attacker is dazzled. | Frieren, the spell that cleans bronze statues | Helpful | — | aura, lua | Light |
| Flower Field | A field of glowing flowers grows; allies inside cannot be feared and fallen allies leave a lingering glow that heals. | Frieren, flower-field spell (Flamme) | Helpful | — | aura, lua | Light, Life |
| Hidden Mana | The bearer's level and health look lower to others: weaker monsters attack it eagerly and strong ones ignore it. | Frieren, mana concealment | Both | — | client, lua | Mind, Shadow |
| Mimic Shell | The bearer looks like a treasure chest; whoever tries to open it is bitten and held. | Frieren, mimics | Helpful | — | aura (transform), lua (gossip hook) | Shadow |
| Curse of Ascent | Every bit of height the target gains hurts (nausea, then bleeding, then worse); going down is free. | Made in Abyss, the Curse of the Abyss | Harmful | Ascent Grace: climbing heals the bearer | lua (height tracking) | Earth, Decay |
| Proxy Vessel | A linked companion absorbs every harmful effect put on the bearer until it collapses. | Made in Abyss, curse-repelling cartridges (Bondrewd) | Helpful | — | lua (helper) | Shadow |
| Value Exchange | The bearer pays part of its max health as "value" to buy a chosen buff, and gets the health back when the effect ends. | Made in Abyss, the Ilblu value economy | Both | — | lua | Life |
| Wish-Shape | The target's body slowly reshapes toward what it does most: casters grow mana, runners grow speed, fighters grow arms. | Made in Abyss, Cradle of Desire | Both | — | lua | Life, Mind |
| Down Needle | An arrow on the bearer's minimap always points to the nearest way down: caves, cellars, dungeon entrances. | Made in Abyss, Star Compass | Helpful | — | client | Earth |
| Voice Thief | Creatures in the area repeat party members' recent words to lure the target away from its group. | Made in Abyss, corpse-weepers | Harmful | — | lua (chat hook) | Mind |
| Mushroom Bloom | The target sprouts mushrooms; if it dies while affected, its body becomes a mushroom patch that spores nearby foes. | Dorohedoro, mushroom smoke (En) | Harmful | — | lua | Life, Decay |
| Living Dismantle | The target comes apart into living pieces: it cannot act or wield anything, but it also takes no damage until reassembled. | Dorohedoro, dismantling smoke (Shin) | Both | — | aura (banish-like stasis) | Decay |
| Second Breath | If the bearer dies it stands back up, but as the brewer's hungry undead servant for a while. | Dorohedoro, resurrection smoke (Kikurage) | Both | — | lua | Shadow, Life |
| Bound Hex | The effect cannot be dispelled; it ends early only if the person who applied it dies. | Dorohedoro, curse rules (Kaiman's curse) | Harmful | Hex Mirror: a curse on the bearer kills its caster first if they try to remove it | lua | Shadow |
| Black Powder | Every spell the target casts burns some of its own health and mana. | Dorohedoro, devil's black powder | Harmful | — | aura, lua | Shadow, Heat |
| Third Nail | When the bearer hits the same target three times with a marked weapon, a giant crushing blow lands, and the bearer loses max health for each use. | Chainsaw Man, Curse Devil | Both | — | lua | Shadow |
| Endless Floor | Anyone who walks out of the area reappears on the opposite edge, so the zone cannot be left. | Chainsaw Man, Eternity Devil | Harmful | — | lua | Motion, Space (new) |
| Citizen Proxy | Damage to the bearer is redirected onto nearby neutral critters and bystanders, one at a time. | Chainsaw Man, Control Devil contract | Helpful | — | lua | Mind, Shadow |
| Guilt Edge | The bearer's weapon grows stronger for every ally who died near it this fight, and more fragile when no one has. | Chainsaw Man, War Devil | Both | — | lua | Shadow |
| Fear Hand | Enemies near the bearer that are afraid (feared, fleeing, below 20%) are choked silent by an invisible hand. | Chainsaw Man, Ghost Devil | Helpful | — | lua | Shadow, Mind |
| Lifespan Forge | The bearer burns the remaining duration of its own buffs to make weapons, damage scaled to the time spent. | Chainsaw Man, Angel Devil | Helpful | — | lua | Life, Light |
| Vain Fox | The bearer's next attack is a huge fox bite, but the fox only answers if the bearer's face is showing (helmet hidden). | Chainsaw Man, Fox Devil | Helpful | — | lua (hide-helm flag) | Life |
| Upward Fall | The target falls up into the sky for a few seconds, then drops back down. | Chainsaw Man, Falling Devil | Harmful | Featherfall Reversal: the bearer drifts down from any fall | aura (hover/knock up), lua | Motion, Earth |
| Hunger Tax | Half of every heal the target receives is eaten and fed to whoever applied the effect. | Chainsaw Man, Famine Devil | Harmful | — | lua | Decay |
| Negative Ghost | A ghost passes through the target and leaves it crushed by gloom: it kneels, mutters sad lines and cannot attack. | One Piece, Negative Hollow (Perona) | Harmful | Bright Mood: the bearer cannot be pacified or made to kneel | aura (pacify), lua (emote) | Shadow, Mind |
| Age Shift | The target's age shifts: young is small, quick and weak; old is slow, frail and full of mana. | One Piece, Toshi Toshi no Mi (Jewelry Bonney) | Both | — | aura (scale, stats) | Life, Time (new) |
| Chosen Weight | The bearer picks its weight on each jump: heavy to slam and ignore knockback, light to float. | One Piece, Kilo Kilo no Mi (Miss Valentine) | Helpful | — | aura, lua | Earth |
| Slow Beam | The target is slowed to a crawl; every hit it receives meanwhile is stored and lands at once when the slow ends. | One Piece, Noro Noro no Mi (Foxy) | Harmful | — | lua | Motion |
| Forgotten Toy | The target becomes a toy that its own party forgets: it disappears from party frames and must obey the brewer. | One Piece, Hobi Hobi no Mi (Sugar) | Harmful | Remembered: the bearer cannot be removed from its group or charmed | aura (transform), client | Mind |
| Washed and Hung | The target is scrubbed of all buffs and comes out meek: it cannot attack and hangs rooted, drying, for a while. | One Piece, Woshu Woshu no Mi (Tsuru) | Harmful | Fresh Laundry: the bearer sheds one harmful effect every few seconds | aura | Water (new), Mind |
| Rusting | Each hit the target takes rusts its gear: armor and weapon durability drop sharply. | One Piece, Sabi Sabi no Mi (Shu) | Harmful | Oiled: the bearer's gear takes no durability loss | lua | Decay, Earth |
| Ripening | Every effect on the target ages to its end instantly: buffs expire, damage over time ticks all at once. | One Piece, Juku Juku no Mi (Shinobu) | Both | — | lua | Time (new) |
| Dead Calm | No sound in the area: no voice-cast spells, no footsteps heard, chat /say does not carry. | One Piece, Nagi Nagi no Mi (Corazon) | Both | — | aura (silence), client (mute) | Sound (new) |
| Fusion | Two targets merge into one body with pooled health and both kits, but control alternates between them. | One Piece, Gocha Gocha no Mi (body fusion) | Both | — | lua | Life |
| Life or Death | The target faces a question; if it shows fear (flees or uses a defensive) within a few seconds, part of its max health is taken and given to the bearer. | One Piece, Soru Soru no Mi (Big Mom) | Harmful | — | lua | Mind, Life |
| Stiff Flag | The target's body goes stiff as a pole: it can move but cannot turn. | One Piece, Hira Hira no Mi (Diamante) | Harmful | — | lua, client | Storm |
| Leash | The target must follow the bearer's movements at a fixed distance. | One Piece, Peto Peto no Mi | Harmful | — | lua | Mind, Motion |
| Shadowless | The target has no shadow: direct sunlight burns it, darkness is safe. | One Piece, Kage Kage no Mi (Moria) | Harmful | — | lua, client | Shadow, Light |
| Stone Admiration | Enemies who keep facing the bearer for more than two seconds slowly turn to stone. | One Piece, Mero Mero no Mi (Hancock) | Helpful | — | lua (facing check) | Earth |
| Underdog Banner | Allies near the bearer get bigger buffs the weaker they are compared with the enemy. | One Piece, Kobu Kobu no Mi (Belo Betty) | Helpful | — | lua | Light |
| Food Honor | The bearer's food and drink only work if consumed properly (bow or pray, then sit still); rushed eating spoils them. | Toriko, food honor | Both | — | lua (emote hook) | Life |
| Two-Mouth Herb | Two players who eat at the same moment both get a large buff; if one is late, both get sick. | Toriko, Ozone Herb | Helpful | — | lua | Life |
| Bubble Calm | A strong regeneration that pops the moment the bearer's heart races: any damage taken or sprinting ends it. | Toriko, Shabon Fruit | Helpful | — | aura (interrupt flags) | Life |
| Inner Glutton | A hunger demon inside boosts the bearer's power but must be fed every minute, or it bites. | Toriko, appetite demons | Both | — | lua | Life, Heat |
| Rainbow Poison | The poison on the target cycles color every few seconds; a cure only works if it matches the current color. | Toriko, Coco's poisons | Harmful | — | lua, client | Decay |
| Rage Meter | A hidden meter fills with every miss, hit taken and slight; at 100% the bearer erupts into a huge power state. | Mob Psycho 100, Mob's emotion meter | Helpful | — | lua, client (meter) | Mind |
| Devotion Tree | A sapling sprouts; hostile creatures near it fall into devotion to the brewer and stop attacking. | Mob Psycho 100, Divine Tree (Dimple) | Helpful | — | aura (force reaction), lua | Life, Mind |
| Mundane Bane | The target (a spirit, ghost or elemental) takes real damage from plain things: salt, water, thrown rocks. | Mob Psycho 100, Reigen's Salt Splash | Harmful | — | lua | Earth |
| Lead Blocks | Each hit adds a heavy block to the target: no damage, but each block makes it slower and stops jumping. | World Trigger, Lead Bullet | Harmful | — | aura | Earth |
| Gaze Blink | The bearer can blink to where it is looking; the cooldown scales with distance. | World Trigger, Teleporter | Helpful | — | lua | Motion |
| Ghost Pings | The target's minimap fills with fake enemy dots. | World Trigger, Dummy Beacon | Harmful | — | client | Mind |
| Cubing Field | Projectiles entering the area turn into inert cubes that drop and can be picked up for mana. | World Trigger, Alektor (Hyrein) | Helpful | — | lua | Earth, Geometry (new) |
| Homing Star | Allies' projectiles curve toward the marked target and cannot miss it. | World Trigger, Starmaker | Harmful | — | aura (hit chance), lua | Light |
| Upside-Down World | The target's left and right, up and down are swapped, and attacks seem to come from the wrong side. | Bleach, Sakanade (Shinji) | Harmful | Plumb Line: the bearer's controls cannot be inverted or confused | client | Mind |
| Sense Cutoff | The target loses sight, sound and nameplates and is left with only touch. | Bleach, Suzumushi Tsuishiki: Enma Korogi (Tosen) | Harmful | — | client | Shadow |
| Severed Nerve | The limb that was struck stops obeying but still hurts: arm hit means no attacks, leg hit means no movement. | Bleach, Ashisogi Jizo (Mayuri) | Harmful | — | aura (disarm, root) | Decay |
| Stored Mercy | Every point of healing the bearer gives is saved; when the store is full, its next attack unleashes it as damage. | Bleach, Hisagomaru (Hanataro) | Helpful | — | lua | Life |
| Peacock Vines | Vines on the target drain its mana and bloom; the brewer can eat the flowers to heal. | Bleach, Ruri'iro Kujaku (Yumichika) | Harmful | — | aura (leech), lua | Life, Decay |
| High Ground Tag | In the area, whoever stands higher deals extra damage and takes less. | Bleach, Takaoni game (Shunsui's Katen Kyokotsu) | Both | — | lua | Earth |
| Color Tag | A color is named; only units wearing or marked with that color take damage for a while. | Bleach, Iro-oni game (Shunsui's Katen Kyokotsu) | Both | — | lua, client | Light |
| Tragic Play | Bearer and target are linked in a tragedy in acts: first shared wounds, then shared sickness, then a shared final blow. | Bleach, Katen Kyokotsu: Karamatsu Shinju (Shunsui) | Both | — | lua | Shadow |
| Marked Limbs | Each eye-mark on the target hands one body part to the brewer: arms (disarmed), legs (forced to walk). | Bleach, Amor (Zommari) | Harmful | — | lua | Mind |
| Organ Doll | A doll copy of the target appears; hitting the doll hurts the target and ignores its armor. | Bleach, voodoo doll (Szayelaporro) | Harmful | — | lua (helper) | Shadow |
| Lethal Dose | Any single heal, buff or hit on the target above a set amount is turned into poison. | Bleach, The Deathdealing (Askin) | Harmful | Tolerance: the bearer is immune to the strongest instance of anything it receives | lua | Decay |
| Applause Power | The bearer grows stronger for every cheer emote from nearby players. | Bleach, The Superstar (Mask De Masculine) | Helpful | — | lua (emote hook) | Light |
| Antithesis | The wounds of bearer and target since the effect began are swapped when it ends. | Bleach, The Antithesis (Uryu) | Both | — | lua | Light, Shadow |
| Bad Luck Shunt | Bad luck that would hit the bearer (a crit taken, a failed roll) is shunted to a random nearby ally. | Bleach, The Balance (Jugram) | Both | — | lua | Fortune (new) |
| Wounded Growth | The more damage the bearer takes, the bigger and stronger it grows. | Bleach, The Miracle (Gerard) | Helpful | — | aura (scale), lua | Life |
| Even Trade | Every gain costs an equal loss: each heal the bearer receives drains the same amount of mana, each hit it lands costs it a slice of health. | Fullmetal Alchemist, Equivalent Exchange | Both | — | lua | Balance (new) |
| Volatile Touch | Anything the bearer touches is primed; a second touch detonates it. | Fullmetal Alchemist, Kimblee | Helpful | — | lua | Heat |
| Pulse Markers | The bearer plants stakes; spells cast at one stake can come out of another. | Fullmetal Alchemist, alkahestry (Mei Chang) | Helpful | — | lua | Earth |
| Dead Circle | In the area, one chosen school of magic stops working entirely; all others work normally. | Fullmetal Alchemist, Father's alchemy suppression | Both | — | aura (school lock) | Earth |
| Unmaking Hand | The bearer's hand can only take things apart: it breaks shields, traps and gear durability but cannot heal or build. | Fullmetal Alchemist, Scar's right arm | Both | — | lua | Earth |
| Blood Seal | The bearer's soul is tied to an equipped item: it ignores one death, but if disarmed it is stunned. | Fullmetal Alchemist, Al's blood seal | Both | — | lua | Shadow |
| Rebound Toll | If the bearer stacks power past a cap, the effect takes a toll: a limb stops working for a while. | Fullmetal Alchemist, alchemic rebound | Harmful | — | lua | Mind |
| Light-Shy | The target is pained by light (sun, torches, light spells) but sees perfectly in darkness. | Mushishi, light-eating mushi (The Light of the Eyelid) | Both | — | lua, client | Light, Shadow |
| Silent Horns | The target's world goes silent, but it can hear quiet things: stealthed enemies are revealed to it. | Mushishi, sound-eating mushi (Tender Horns) | Both | — | client, aura (detect stealth) | Sound (new) |
| Leaking Nightmare | Whenever the target sits or rests, its nightmares leak out as hostile phantoms around it. | Mushishi, The Pillow Pathway | Harmful | — | lua | Mind |
| Bamboo Loop | The target cannot leave the area: every exit bounces it back, unless it carries an item from outside. | Mushishi, Inside the Cage | Harmful | — | lua | Life, Earth |
| False Spring | The area blooms: everything inside regenerates fast, but anyone who stands still too long falls into a long sleep. | Mushishi, Pretense of Spring | Both | — | lua | Life |
| Memory Eater | Each minute the target forgets one thing: a random ability vanishes from its bars and tracked quests clear. | Mushishi, Sunrise Serpent | Harmful | — | client, lua | Mind |
| Sky Tether | The target becomes weightless and drifts upward, held down only while an ally stays next to it. | Mushishi, String from the Sky | Harmful | — | lua | Storm, Motion |
| Rust Voice | Anyone who speaks in the area spreads rust and slowness around; only silence stops it. | Mushishi, The Sound of Rust | Harmful | — | lua (chat hook) | Decay, Sound (new) |
| Fortune Eye | The bearer sees a few seconds ahead (enemy spells shown early) but each use shrinks its view distance. | Mushishi, Eye of Fortune, Eye of Misfortune | Both | — | client | Mind, Light |
| Inner Snow | The target is immune to cold but warmth hurts: heals over time and fire buffs damage it. | Mushishi, Beneath the Snow | Both | — | lua | Cold, Heat |
| Spoiling Hands | The target's hands lure animals from afar and spoil meat: food rots and beasts come running. | Mushishi, The Hand That Caresses the Night | Harmful | — | lua | Decay, Life |
| Lake Follower | A watery double trails the target, draining it, and can only be shaken off by crossing running water. | Mushishi, Mirror Lake | Harmful | — | lua (helper) | Water (new) |
| Lightning Rod | Lightning strikes the target every few seconds in storms, and allies near it get struck too. | Mushishi, Lightning's End | Harmful | Grounded: the bearer redirects storm damage into the ground | lua | Storm |
| Rain-Kin | The target grows webbed hands: fast swimming and water breathing, but it dries out and takes damage away from water. | Mushishi, Azure Waters | Both | — | lua | Water (new) |
| Past-Life Memory | The target remembers a past life: it gains one random ability from another class. | Mushishi, Tree of Eternity | Helpful | — | lua | Mind |
| Ink Glyph | A buff glyph inked on the bearer is strong but breaks if the bearer is struck by anything sharp. | Witch Hat Atelier, broken-seal rule | Helpful | — | lua | Mind |
| Skin Glyph | A glyph drawn on the body reshapes it (wings, claws); no dispel removes it, only washing it off with water. | Witch Hat Atelier, forbidden body magic | Both | — | lua | Life |
| Drawn Doorway | Two inked circles are linked: stepping into one brings you out of the other. | Witch Hat Atelier, window travel glyphs | Helpful | — | lua | Motion |
| Spreading Stone | Stone creeps from the point of contact; allies can scrape it off by interacting with the target. | Witch Hat Atelier, petrification (Coco's mother) | Harmful | — | lua | Earth |
| Written Name | The target's name is written into the brewer's book, so the brewer can call it to its side once. | Natsume's Book of Friends, the Book of Friends | Harmful | — | lua | Mind |
| Worship-Fed | The bearer's buff grows with each nearby player who prays toward it and fades when ignored. | Natsume's Book of Friends, the fading god (Tsuyukami) | Helpful | — | lua (emote hook) | Light |
| Shared Sight | While standing beside the bearer, an ally also sees spirits and invisible creatures. | Natsume's Book of Friends, Natsume's spirit sight | Helpful | — | aura (see invisible), lua | Mind |
| Three Truths Lock | The curse can only be dispelled by someone who has learned three facts about its source. | Mononoke, the Medicine Seller's sword (form, truth, reason) | Harmful | — | lua, client | Mind, Light |
| Deepest Fear | The target is held rooted and silent until it says out loud what it fears most. | Mononoke, Umibozu | Harmful | — | lua (chat hook) | Mind, Water (new) |
| Incense Riddle | The area holds layered scents, each tied to a buff; guess the right scent to get it, a wrong guess poisons you. | Mononoke, Nue (incense game) | Both | — | lua, client | Mind |
| Faceless | The target loses its name and face: no nameplate and no target name, so no one can find it by name. | Mononoke, Noppera-bo | Both | — | client | Shadow |
| Fair Price | The bearer gets a strong buff; ending it early costs a random thing it values (its best consumable, its longest buff). | xxxHolic, Yuko's price for a wish | Both | — | lua | Balance (new) |
| Inevitable | Whatever last happened to the bearer (crit, dodge, miss) happens again the next time. | xxxHolic, hitsuzen | Both | — | lua | Fortune (new) |
| Spirit Bait | The target draws the attention of every spirit, undead and elemental in a wide radius. | xxxHolic, Watanuki | Harmful | — | lua, aura (threat) | Shadow |
| Lent Eye | The bearer and an ally share one eye: one of them sees through the other's view. | xxxHolic, Watanuki and Doumeki's shared eye | Both | — | client, aura (bind sight) | Mind |
| Word-Spirit | Words the target says about itself come a little true: "I'm fine" heals, "I'm doomed" hurts. | xxxHolic, word-spirits (kotodama) | Both | — | lua (chat hook) | Mind |
| Phone Demon | A blade spirit guards the bearer but obeys whoever holds the linked charm item, so stealing the charm steals the guard. | Bungo Stray Dogs, Demon Snow (Kyouka) | Both | — | lua | Cold |
| Madness Doll | Anyone who damages the bearer is marked; when the doll tears, every marked attacker turns on its allies. | Bungo Stray Dogs, Dogra Magra (Q) | Helpful | — | lua | Mind |
| Hungry Strength | The bearer's strength rises with hunger (time since last food buff) and drops once it eats. | Bungo Stray Dogs, Undefeated by the Rain (Kenji) | Helpful | — | lua | Life |
| Brink Mending | The heal only fires once the bearer is nearly dead, but then it restores it fully. | Bungo Stray Dogs, Thou Shalt Not Die (Yosano) | Helpful | — | aura, lua | Life |
| Lemon Grenade | Fruit and loot dropped near the bearer explode on others; the bearer is immune to these blasts. | Bungo Stray Dogs, Lemon Bomb (Kajii) | Helpful | — | lua | Heat |
| Mystery Book | The target is pulled into a pocket room and must find the hidden clue to get out. | Bungo Stray Dogs, Black Cat in the Rue Morgue (Poe) | Harmful | — | lua (phase) | Mind |
| Spent Power | The bearer's stats rise with the coin it spends during the effect. | Bungo Stray Dogs, The Great Fitzgerald | Helpful | — | lua | Wealth (new) |
| Plague Carrier | Everyone in the zone sickens until the plague's carrier, one hidden unit, is struck down. | Bungo Stray Dogs, A Feast in Time of Plague (Pushkin) | Harmful | — | lua | Decay |
| Self-Belief | The bearer's power rises while it acts heroically (facing a stronger foe, standing in front of allies) and falls when it retreats. | Fire Force, Arthur Boyle | Helpful | — | lua | Heat, Mind |
| Kinetic Bank | Hits on the bearer are softened and their force stored, then released all at once as a shockwave. | Fire Force, Charon | Helpful | — | lua | Motion |
| Ignition Sense | The bearer sees glowing lines where fires, blasts and attacks are about to land. | Fire Force, Inca Kasugatani | Helpful | — | client | Heat |
| Stolen Treasure | A spirit steals one thing from the target (a bag item or an ability) and the target must chase it down to get it back. | Dandadan, Turbo Granny | Harmful | — | lua (helper) | Shadow, Motion |
| Grudge Eye | When the target's anger fills (from being hit), it is possessed and attacks everything near it, allies included. | Dandadan, Evil Eye (Jiji) | Harmful | — | lua | Shadow, Mind |
| Mother's Hair | Strands of hair guard the bearer and wrap up anyone who hurts it. | Dandadan, Acrobatic Silky | Helpful | — | lua | Life |
| Touch Misfortune | Anyone who touches the bearer in melee suffers random disasters around them. | Undead Unluck, Unluck (Fuuko) | Both | — | lua | Fortune (new) |
| Inverted Intent | The target's intent is reversed: its harmful spells heal enemies and its heals hurt allies. | Undead Unluck, Untruth (Shen) | Harmful | — | lua | Mind |
| Against Conscience | Anyone who targets the bearer is pushed to act against its role: healers lash out, tanks back off. | Undead Unluck, Unjustice (Juiz) | Helpful | — | lua | Mind |
| Runaway | Once the target reaches full speed it cannot slow down; trying to stop makes it faster, and only a heavy hit ends it. | Undead Unluck, Unstoppable (Sparx) | Both | — | aura (minimum speed), lua | Motion |
| Frozen Numbers | Nothing about the target can change: no healing, no damage, no effects added or removed. | Undead Unluck, Unchange (Gina) | Both | — | lua | Stasis (new) |
| Mutual Stillness | The target cannot move while the bearer looks at it and stays still itself. | Undead Unluck, Unmove (Chikara) | Helpful | — | lua | Earth |
| Stance Strike | After the bearer holds a stance for two seconds, its next attack cannot be dodged, parried or blocked. | Undead Unluck, Unavoidable (Void) | Helpful | — | aura, lua | Motion |
| No Mending | Damage the bearer deals cannot be healed until the bearer dies or the effect ends. | Undead Unluck, Unrepair (Rip) | Helpful | Mendable: wounds on the bearer can always be healed, even through anti-heal | aura (heal block), lua | Decay |
| Blink Vanish | The bearer turns invisible for a moment every time it "blinks", every few seconds. | Undead Unluck, Unseen (Sean) | Helpful | — | lua, client | Shadow |
| Unperceived | No one notices the bearer: it drops from party frames, nameplates and chat, even for allies. | Undead Unluck, Unknown (Akira) | Both | — | client | Mind |
| Bottomless | The bearer's ammo and reagents are not used up. | Undead Unluck, Undecrease (Creed) | Helpful | — | aura (no reagent use) | Earth |
| Sheathed Ground | No one in the area can draw a weapon, the bearer included. | Undead Unluck, Undraw (Yusai) | Both | — | aura (disarm) | Motion |
| Fireless | Nothing in the area can catch fire: fire spells fizzle, but plain heat still hurts. | Undead Unluck, Unburn (Enjin) | Both | — | aura | Heat |
| Eggshell | The target is sealed in an egg that the brewer can pick up and carry. | Undead Unluck, Unback (Backs) | Harmful | — | lua | Life |
| Wordless Shield | The bearer cannot chat or emote, but attacks on nearby allies count as "messages" to it and are absorbed. | Undead Unluck, Untell (Tella) | Helpful | — | lua | Mind |
| Fair Copy | If the target has the bearer targeted as an enemy, the bearer copies one of its abilities. | Undead Unluck, Unfair (Billy) | Helpful | — | lua | Mind |
| Boundary Collar | The target is tied to an area; leaving it or hitting a named unit detonates the collar. | Akudama Drive, the explosive collars | Harmful | — | lua | Heat |
| Fae Feast | Anyone who eats in the area cannot leave it until dawn, but is fully healed. | The Ancient Magus' Bride, fairy food | Both | — | lua | Life |
| Muse's Kiss | The bearer's spells and crafts turn brilliant (more crits, better quality) but every success costs it some life. | The Ancient Magus' Bride, Leanan Sidhe | Both | — | lua | Life, Mind |
| Redcap Thirst | The bearer is strong but must deal damage every few seconds, or its cap dries and it bleeds. | The Ancient Magus' Bride, redcaps | Both | — | lua | Life, Heat |
| Rot and Renew | The bearer rots and regrows all the time and can graft a part from a fresh corpse for a bonus. | The Ancient Magus' Bride, Cartaphilus | Both | — | lua | Decay, Life |
| Overflowing Vessel | The bearer soaks up mana absurdly fast; mana it doesn't spend overflows and hurts it. | The Ancient Magus' Bride, Sleigh Beggy (Chise) | Both | — | lua | Mind, Life |
| Changeling | The target is swapped for a fae double that looks the same but whose loyalties are reversed. | The Ancient Magus' Bride, changelings | Harmful | — | lua | Mind |
| Eye Hijack | The target's view is swapped with someone else's: it sees what another unit sees. | Blood Blockade Battlefront, All-Seeing Eyes of the Gods (Leo) | Harmful | — | client, aura (bind sight) | Mind |
| Thinned Existence | The bearer becomes faint and physical hits pass through, but if it stays thin too long it loses its buffs. | Blood Blockade Battlefront, existence dilution (Chain) | Both | — | aura, lua | Shadow |
| True-Name Seal | The target cannot die until someone types its true name, unscrambled from clues. | Blood Blockade Battlefront, Blood Breed names | Both | — | lua (chat hook) | Mind, Light |

## Ten favourites

1. **Compound Interest** (Hunter x Hunter): a debuff with a visible ticking debt turns every fight into a race: burst the target before the interest decides it, or let the debt mature. The ward (damage spread out with no interest) is a natural long elixir for tanks.
2. **Curse of Ascent / Downhill Rot** (Made in Abyss, JoJo): one flask decides which way is dangerous on a hill. In open-world zones with real terrain, this makes routing and kiting matter.
3. **Scale of Obedience** (Frieren): the fight turns into a mana-management bet. Players learn to bait spending before the scale is weighed, and the ward-less design keeps it a pure gamble.
4. **Clap Swap** (Todo, Goreinu): cheap to script (emote hook plus teleport) and it gives huge comedy and skill expression: swapping a healer out of a cleave, or the boss into the fire.
5. **Courtroom** (Higuruma): the world remembers what you did. Looting corpses or killing a neutral earlier becomes evidence, which makes alchemy feel tied to how you play.
6. **Fastest Thing Dies** (Notorious B.I.G.): a simple area rule that flips instincts: everyone freezes, and whoever panics first draws the hunter. Great as a trap or a thrown flask in PvP.
7. **Word-Spirit** (xxxHolic): chat becomes a mechanic. "I'm fine" heals a little, "I'm doomed" hurts. It is easy with a chat hook, and players will make a game of their own lines.
8. **Endless Floor** (Eternity Devil): a looping cloud is a perfect smoke-bomb trap for corridors and doorways, and it needs no new art, only edge teleports.
9. **Rainbow Poison** (Toriko): a cleansing minigame: the cure has to match the current color, which rewards attention and makes alchemist allies valuable.
10. **Frozen Numbers** (Unchange): one state that is a curse or a lifeline depending on timing: drink it at 5% health to lock yourself alive, or splash it on a boss to stop its heals.

## Sources consulted

- [Wikipedia: List of Undead Unluck characters](https://en.wikipedia.org/wiki/List_of_Undead_Unluck_characters) (Negator rules)
- [Wikipedia: List of Frieren characters](https://en.wikipedia.org/wiki/List_of_Frieren_characters) (named spells and demon magic)
- [Wikipedia: List of Mushishi episodes](https://en.wikipedia.org/wiki/List_of_Mushishi_episodes) (mushi conditions per episode)
- [Wikipedia: List of Chainsaw Man characters](https://en.wikipedia.org/wiki/List_of_Chainsaw_Man_characters) (devils and contract prices)
- [Hunter x Hunter wiki: Greed Island spell cards](https://hunterxhunter.fandom.com/wiki/List_(G.I_card))
- [Mushishi wiki: Mushi](https://mushishi.fandom.com/wiki/Mushi) and [Kagedama](https://mushi-shi.fandom.com/wiki/Kagedama?oldid=6208) (search summaries)
- Background knowledge of the series for JoJo, Jujutsu Kaisen, Bleach, One Piece, Toriko, World Trigger, Fullmetal Alchemist,
  Witch Hat Atelier, Natsume, Mononoke, xxxHolic, Bungo Stray Dogs, Fire Force, Dandadan, Akudama Drive,
  The Ancient Magus' Bride and Blood Blockade Battlefront. Some fan wikis (Frieren spell list, TV Tropes, Mushishi
  fandom) blocked automated fetches, so a few inspirations rest on memory and should be checked before anyone quotes
  them as canon. Where the exact user of an ability was uncertain, the row names only the ability.
