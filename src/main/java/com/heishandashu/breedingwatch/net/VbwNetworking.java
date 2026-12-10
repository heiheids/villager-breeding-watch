package com.heishandashu.breedingwatch.net;

import com.heishandashu.breedingwatch.ModInfo;
import com.heishandashu.breedingwatch.server.WatchServer;
import io.netty.buffer.ByteBuf;
import net.fabricmc.fabric.api.networking.v1.PayloadTypeRegistry;
import net.fabricmc.fabric.api.networking.v1.ServerPlayNetworking;
import net.minecraft.network.codec.ByteBufCodecs;
import net.minecraft.network.codec.StreamCodec;

/**
 * 网络接线（Fabric 胶水层）。
 *
 * <p>中性部件（接收器槽位、收包兜底、发送接口）已经上提到 {@link NetHub}，
 * 这里只保留 **Fabric 特有的三件事**：</p>
 * <ol>
 *   <li>codec 的缓冲区类型是 {@code ByteBuf}（NeoForge 要 {@code RegistryFriendlyByteBuf}）；</li>
 *   <li>注册入口是静态的 {@code PayloadTypeRegistry.clientboundPlay()/serverboundPlay()}；</li>
 *   <li>发包前要自己 {@code canSend} 判断——对端没装模组时直接跳过。</li>
 * </ol>
 */
public final class VbwNetworking {

    static final StreamCodec<ByteBuf, Payloads.Sync> SYNC_CODEC =
            ByteBufCodecs.STRING_UTF8.map(Payloads.Sync::new, Payloads.Sync::json);
    static final StreamCodec<ByteBuf, Payloads.Ui> UI_CODEC =
            ByteBufCodecs.STRING_UTF8.map(Payloads.Ui::new, Payloads.Ui::json);
    static final StreamCodec<ByteBuf, Payloads.Cmd> CMD_CODEC =
            ByteBufCodecs.STRING_UTF8.map(Payloads.Cmd::new, Payloads.Cmd::json);

    private VbwNetworking() {}

    /** 公共侧注册：信道类型 + 服务端接收器。 */
    public static void registerCommon() {
        PayloadTypeRegistry.clientboundPlay().register(Payloads.Sync.TYPE, SYNC_CODEC);
        PayloadTypeRegistry.clientboundPlay().register(Payloads.Ui.TYPE, UI_CODEC);
        PayloadTypeRegistry.serverboundPlay().register(Payloads.Cmd.TYPE, CMD_CODEC);

        NetHub.SENDER = (player, payload) -> {
            if (ServerPlayNetworking.canSend(player, payload.type())) {
                ServerPlayNetworking.send(player, payload);
            }
        };

        ServerPlayNetworking.registerGlobalReceiver(Payloads.Cmd.TYPE, (payload, ctx) -> {
            String json = payload.json();
            ctx.server().execute(() -> {
                try {
                    WatchServer.onCommand(ctx.player(), json);
                } catch (Throwable t) {
                    ModInfo.LOG.warn("[VBW] 处理客户端指令失败：{}", t.toString());
                }
            });
        });
    }
}
