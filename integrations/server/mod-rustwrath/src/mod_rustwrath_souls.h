#ifndef MOD_RUSTWRATH_SOULS_H
#define MOD_RUSTWRATH_SOULS_H

class Player;

// S02-04: the server half of Souls combat. The core keeps a per-player state
// (RustWrath::Souls): stamina, regeneration, the roll's i-frame window, the attack window and
// the poise buffer. This feature ticks it from PlayerScript::OnPlayerUpdate, sends it to the
// client as `RWROW\tsouls\t<player guid low>\tstamina=<n>\tmax_stamina=<n>\tpoise=<n>\t
// max_poise=<n>\tbroken=<0|1>`, and clears it at logout. The rules and tuning stay in
// integrations/ale/rustwrath_souls.lua, which pushes them through the ALE RWSouls methods.
namespace RustWrathSouls
{
    // Sends the player's Souls state as one row.
    void SendRow(Player* player);
}

void AddRustWrathSoulsScripts();

#endif
