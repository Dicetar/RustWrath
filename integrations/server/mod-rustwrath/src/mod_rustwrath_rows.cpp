#include "mod_rustwrath_rows.h"

#include "Player.h"
#include "RWChannel.h"
#include "WorldPacket.h"
#include "WorldSession.h"

namespace RustWrathRows
{
    void Send(Player* player, std::string const& text)
    {
        if (!player)
            return;

        WorldSession* session = player->GetSession();
        if (!session)
            return;

        if (session->HasRWChannel())
        {
            WorldPacket data(SMSG_RW_MESSAGE, 2 + 5 + 1 + sizeof(uint32) + text.length());
            data << uint8(RWChannel::Version);
            data << uint8(RWChannel::KindMessage);
            data << std::string("RWROW"); // cstring: the prefix, NUL included
            data << uint32(text.length());
            if (!text.empty())
                data.append(reinterpret_cast<uint8 const*>(text.data()), text.length());
            session->SendPacket(&data);
            return;
        }

        // The whisper lane a stock server reads: the same shape the ALE bridge sends.
        std::string const fullmsg = "RWROW\t" + text;
        WorldPacket data(SMSG_MESSAGECHAT, 100);
        data << uint8(CHAT_MSG_WHISPER);
        data << int32(LANG_ADDON);
        data << player->GetGUID();
        data << uint32(0);
        data << player->GetGUID();
        data << uint32(fullmsg.length() + 1);
        data << fullmsg;
        data << uint8(0);
        session->SendPacket(&data);
    }
}
