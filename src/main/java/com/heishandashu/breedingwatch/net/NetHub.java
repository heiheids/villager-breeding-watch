package com.heishandashu.breedingwatch.net;

import com.heishandashu.breedingwatch.ModInfo;
import java.util.function.Consumer;
import org.slf4j.Logger;

/**
 * 加载器无关的网络中枢。
 *
 * <p>26.4 两个加载器的 payload 声明确实不同：Fabric 的 {@code PayloadTypeRegistry} 收
 * {@code StreamCodec<ByteBuf, T>}，NeoForge 的 {@code PayloadRegistrar} 要
 * {@code StreamCodec<? super RegistryFriendlyByteBuf, T>}。所以 **codec 与注册都留在胶水层**
 * （各自的 {@code VbwNetworking}），这里只放两端都要用的中性部件：</p>
 *
 * <ul>
 *   <li>{@link #SENDER} —— 服务端发单个玩家，由胶水层注入实现；</li>
 *   <li>{@link #CLIENT_SENDER} —— 客户端发包，由客户端入口注入；</li>
 *   <li>{@link #ON_SYNC} / {@link #ON_UI} —— 客户端接收器，未就绪时为 null；</li>
 *   <li>{@link #handleSync} / {@link #handleUi} —— 收包兜底，绝不抛异常。</li>
 * </ul>
 */
public final class NetHub {

    /** 服务端 → 单个玩家。胶水层在注册网络时注入。 */
    public static volatile PacketSender SENDER = (player, payload) -> {
    };

    /** 客户端 → 服务端。未注入时 {@code ClientHub} 跳过发送。 */
    public static volatile ClientSender CLIENT_SENDER;

    public static volatile Consumer<String> ON_SYNC;
    public static volatile Consumer<String> ON_UI;

    private NetHub() {}

    public static void handleSync(String json) {
        Consumer<String> h = ON_SYNC;
        if (h == null) {
            LOG.warn("[VBW] 收到 {} 字节快照但没有接收器，已忽略", json == null ? 0 : json.length());
            return;
        }
        h.accept(json);
    }

    public static void handleUi(String json) {
        Consumer<String> h = ON_UI;
        if (h == null) {
            LOG.warn("[VBW] 收到界面指令但没有接收器，已忽略");
            return;
        }
        h.accept(json);
    }

    private static final Logger LOG = ModInfo.LOG;
}
