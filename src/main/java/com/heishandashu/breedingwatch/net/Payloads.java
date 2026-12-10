package com.heishandashu.breedingwatch.net;

import com.heishandashu.breedingwatch.ModInfo;
import net.minecraft.network.protocol.common.custom.CustomPacketPayload;
import net.minecraft.resources.Identifier;

/**
 * 三个 JSON 文本包的**类型定义**（两个加载器共享）。
 *
 * <p>内容一律是 JSON 字符串：调试时日志里能直接看懂，也不必为每个字段维护 codec。</p>
 *
 * <p><b>这里只有 {@code Type}，没有 {@code CODEC}</b>：26.4 两个加载器对 codec 的要求不同
 * （Fabric 收 {@code StreamCodec<ByteBuf, T>}，NeoForge 收
 * {@code StreamCodec<? super RegistryFriendlyByteBuf, T>}），一份写法编不过另一份。
 * codec 与注册都放在各自胶水层的 {@code VbwNetworking} 里。</p>
 */
public final class Payloads {

    private Payloads() {}

    private static Identifier id(String path) {
        return Identifier.fromNamespaceAndPath(ModInfo.MOD_ID, path);
    }

    /** S2C：评估快照（含统计）。 */
    public record Sync(String json) implements CustomPacketPayload {
        public static final Type<Sync> TYPE = new Type<>(id("sync"));

        @Override
        public Type<? extends CustomPacketPayload> type() {
            return TYPE;
        }
    }

    /** S2C：界面指令（打开详情页 / 记录交易界面对应村民 / 要求客户端重发开关）。 */
    public record Ui(String json) implements CustomPacketPayload {
        public static final Type<Ui> TYPE = new Type<>(id("ui"));

        @Override
        public Type<? extends CustomPacketPayload> type() {
            return TYPE;
        }
    }

    /** C2S：客户端设置 / 详情请求 / 统计刷新。 */
    public record Cmd(String json) implements CustomPacketPayload {
        public static final Type<Cmd> TYPE = new Type<>(id("cmd"));

        @Override
        public Type<? extends CustomPacketPayload> type() {
            return TYPE;
        }
    }
}
