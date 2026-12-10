package com.heishandashu.breedingwatch;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

/**
 * 两个加载器共享的元信息与日志器。
 *
 * <p>为什么单独一个类：{@code VbwMod} 是**胶水层**（Fabric 的 {@code ModInitializer} /
 * NeoForge 的 {@code @Mod} 入口），内容随加载器不同。业务代码如果直接 import
 * {@code VbwMod}，共享源码就编不过 NeoForge 那份（因为胶水类不在共享源集里）。</p>
 *
 * <p>所以：加载器无关的常量放这里，业务代码只认 {@code ModInfo}。</p>
 */
public final class ModInfo {

    /** 模组 id，同时用作资源命名空间与配置目录名。 */
    public static final String MOD_ID = "villagerbreedingwatch";

    /** 展示名（中英同形，界面文案仍走 i18n）。 */
    public static final String NAME = "villager-breeding-watch";

    /** 作者信息：所有对外产物必须带上。 */
    public static final String AUTHOR = "黑山大叔";
    public static final String HOMEPAGE = "https://space.bilibili.com/19428259";
    public static final String GITHUB = "https://github.com/heiheids";

    public static final Logger LOG = LoggerFactory.getLogger(MOD_ID);

    private ModInfo() {}
}
