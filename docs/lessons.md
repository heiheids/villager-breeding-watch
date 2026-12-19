# 村民繁殖管理器 · 经验与踩坑记录
适用环境：Minecraft 26.4 · Fabric Loader 0.20.1 · Fabric API 0.169.2+26.4
          Loom 1.19.7 · Gradle 9.8.1 · JDK 25 · Windows
          NeoForge 26.4.0.0-beta · ModDevGradle 2.0.148
来源：① 把一份 1.21.1 NeoForge 工程（村民繁殖观测 1.0.0）整体迁移到 26.3 Fabric；
      ② 再从 26.3 适配到 26.4（Fabric + NeoForge 双端）。

> **26.3 → 26.4 只改了三处签名**（见第六节），业务逻辑零改动。
> 本文其余部分记录的 26.3 结论在 26.4 上已经真机复验，仍然成立。

写给下一个接手的人 / 智能体：下面每一条都是这次真实撞到的，按"能不能自己查出来"排序，
越靠前越容易浪费时间。结论都标注了依据。


## 零、真机复测暴露的致命 bug（迁移当天就踩了，务必先看这一段）

0.1 **用 `Long.MIN_VALUE` 当"从未发生"的哨兵，再做时间差 —— 必然整型溢出。**
    现场：客户端 HUD 永远停在"等待服务器数据…"，屏幕上什么都不画。
    日志：`已发送客户端开关给服务器` ✓、`收到 ... 的开关` ✓、`统计文件不存在` ✓，
          但**完全没有** `扫描=N 名村民` 那一行。
    代码：`LAST_SCAN.getOrDefault(uuid, Long.MIN_VALUE)`，然后
          `if (now - last < gate) continue;`
    数学：`now - Long.MIN_VALUE` 在 64 位下溢出，结果仍是负数，
          负数恒小于 gate（正数），于是**每一 tick 都 continue**，扫描从未发生。
    〔实测〕已写 `tools\OverflowProof.java` 打印四个时间点的 `now-last`，全为负。
    修法：用"map 里有没有这条记录"表达"从未扫描"，
          `Long last = map.get(k); if (last != null && tickNow - last < gate) continue;`
          **值不参与任何算术**。同一个坑在 `StatsStore.lastSave`（自动保存）上也存在，一并改成
          `boolean savedOnce`。
    教训：**"哨兵值"和"算术"混用是定时炸弹**。凡是要参与减法的时间戳，
    初值必须是一个真实存在的、接近当前时刻的值；表达"没有"就用 null / Optional / 布尔量。

0.2 **用维度时钟做节拍，下界/末地会静默失效。**
    修好 0.1 之后紧接着发现的第二个同类 bug：
    `long now = sp.level().getDefaultClockTime();` 做扫描闸门。
    但 26.3 的 `data/minecraft/dimension_type/the_nether.json` 里**没有 `default_clock`**，
    且有 `has_fixed_time: true` —— 下界的 `getDefaultClockTime()` 恒为 0。
    后果：进下界后扫一次，之后 `0 - 0 < gate` 恒成立，再也不扫；
    而且这个 bug 只在非主世界复现，主世界测试完全看不出来。
    〔实测〕读 jar 内维度 json 核对；末地同理（`the_end` 有 default_clock 但 `has_fixed_time`）。
    修法：节拍一律用 `server.getTickCount()`（单调递增的服务器 tick 计数），
          **不要用世界/维度时钟做任何"多久一次"的判断**。
    维度时钟只适合"现在游戏内是几点"这类展示用途。

0.3 **客户端的"数据是否过期"同样不能用世界时间。**
    `HUD` 里原本写 `fresh = levelTime - snap.gameTime() <= interval + 6`，
    进下界后 `levelTime` 恒 0，会永远显示"（数据已停止更新）"。
    修法：客户端记录 `lastSnapshotMillis`（收到包的墙钟时间），
          用 `System.currentTimeMillis() - lastSnapshotMillis` 判断，阈值取 `刻数 × 50 ms`。

0.4 **这类 bug 的共同特征：编译通过、无异常、日志不报错，只是"什么都不发生"。**
    所以必须靠**可执行断言 + 源码模式扫描**兜住，不能靠肉眼审代码：
    - `tools\RegressionTest.java`：把事故的两个根因写成断言（含"旧写法确实会溢出"的反证）
    - `tools\check-source.ps1`：扫描 `Long.MIN_VALUE` 哨兵、维度时钟做闸门、
      `render` vs `extractRenderState`、公共源码集是否引用客户端类
    - `tools\diag-log.ps1`：按链路顺序读日志，第一次断在哪一步就报哪一步

0.5 **日志编码：Minecraft 在中文 Windows 上写的 `latest.log` 是 GBK/936，不是 UTF-8。**
    用 `Get-Content -Encoding UTF8` 读会把中文变乱码，
    于是"按中文关键字匹配日志"永远失败（我第一版诊断脚本就因此误判成"模组没加载"）。
    修法：先按 UTF-8 解，若不含预期中文再按 `Encoding.GetEncoding(936)` 解；
    或直接只匹配 `[VBW]` 这个 ASCII 标记 + 其中稳定的英文/数字部分。

0.6 **"按键绑定界面直接显示原始翻译键"——漏了 Minecraft 标准语言文件。**
    现象（真机截图）：按键绑定列表里三行显示成
    `key.villagerbreedingwatch.settings` / `.stats` / `.toggle`，
    分类标题显示成 `key.category.villagerbreedingwatch.main`。
    根因：**Minecraft 里存在两套互不相干的文案文件**：
      a) `assets/<modid>/lang/<code>.json` —— **原版界面**（按键绑定、物品名、
         tooltip、Mod Menu 等）通过 `Component.translatable(key)` 读的就是这一套；
      b) 模组自绘界面的文案（本工程放在 `vbw_lang/`）—— 只有自己的 `Lang.t()` 读它。
    我只做了 (b)，于是自绘的设置/统计/详情界面中文正常，
    但原版按键绑定界面找不到键，直接把键名原样显示出来。
    修法：补 `assets/villagerbreedingwatch/lang/{zh_cn,en_us}.json`，
         只放会被原版界面读取的键：
           key.category.villagerbreedingwatch.main   （分类标题）
           key.villagerbreedingwatch.settings / .stats / .toggle
    键名格式已核对 jar 内原版文件：`key.category.minecraft.movement` 对应
    `KeyMapping.Category(Identifier.minecraft:movement)`，
    即 `Identifier#toLanguageKey("key.category")` = `key.category.<namespace>.<path>`。
    〔实测〕`KeyMapping$Category#label()` 的字节码确实是
    `Component.translatable(id.toLanguageKey("key.category"))`。

0.7 **标准语言文件是全局键空间，没有命名空间隔离。**
    `assets/<modid>/lang/*.json` 的键是全游戏共享的，
    所以**只能放带模组前缀的键**（`key.<modid>.*`、`<modid>.*`）。
    绝对不要把自绘界面的通用键（`ui.done`、`ui.settings_title`、`st.none` 之类）
    也塞进去 —— 那会和别的模组甚至原版撞键，症状是"某个界面文案莫名变成别的东西"，
    而且极难定位。
    自检脚本 `check-jar.ps1` 现在有一条专门断言：
    标准语言文件里除 `key.category.<modid>.*` / `key.<modid>.*` 之外的键一律报错。

0.8 **教训：一个"语言"需求实际上要交两套文件。**
    只要模组有原版界面会读的键（按键绑定、配置项的标题、物品/方块名），
    就必须交 `assets/<modid>/lang/`；
    只要模组有自己的自绘界面，就还要一套自己的文案。
    两者可以共用同一份内容源，但**文件位置和键空间都不一样**，不能只做一套。


## 一、构建链：先把它跑通，再写一行代码

1. **固定工具链，别用系统默认 Java。**
   本机 `where java` 只有一个 JDK 17，而 26.3 需要 JDK 25；
   JDK 25 当时藏在另一个工程目录里，不在 PATH 上。
   做法：构建脚本自动定位 JDK 25（`-Jdk` 参数 → `JAVA_HOME` →
   `.gradle-home\jdks` 下的 toolchain → PATH），只用满足条件的那一个，
   并把 `JAVA_HOME` 与 `PATH` 显式设好，不依赖调用者的环境。
   〔实测〕JDK 17 直接跑会得到与源码无关的插件解析错误，几乎不可读。

2. **GRADLE_USER_HOME 指到工程目录内，并在里面预置 26.3 的 Loom 缓存。**
   本机只有 10808 代理能出去，且那个代理这次是关着的 —— 也就是**必须离线构建**。
   离线能成的唯一原因是缓存已被另一个 26.3 工程预热过（含 `minecraft-merged.jar`）。
   robocopy 复制 2.5 GB 缓存进工程，之后 `--offline` 一次过。
   〔实测〕`--offline` + 预热缓存 = 第一次构建 34 秒（含 Loom 配置）。

3. **`gradle.properties` 必须是纯 ASCII。**
   Gradle 用 `java.util.Properties`（Latin-1）读它，中文注释会变成乱码；
   如果乱码出现在路径类参数里会更糟（会变成非法路径导致 JVM 启动失败）。
   〔实测〕这次先把中文注释写进 `gradle.properties`，读出来是"鏉戞皯绻佹畺…"，
   改成纯英文注释后正常。**代码注释可以中文，这个文件不行。**

4. **PowerShell 5.1 读无 BOM 的 .ps1 会按 ANSI 解码。**
   中文注释乱码后可能把后面的引号/括号吃掉，报的是"Unexpected token ')'"，
   和真正的语法错误完全无关。修法：脚本统一存成 **UTF-8 with BOM**。
   〔实测〕`check-jar.ps1` 一开始就是这个原因解析失败。

5. **用 `write`/文本工具生成 Java 源文件时注意 BOM。**
   带 BOM 的 `.java` 会报 `非法字符: '\ufeff'`。用 `Set-Content -Encoding UTF8`
   在 PS 5.1 下**就是带 BOM 的**，改文件要显式用
   `New-Object System.Text.UTF8Encoding($false)`。

6. **先搭空模组跑通 `build`，再往里填代码。**
   这次顺序是：空入口点 -> `compileJava` 通过 -> 公共层 -> `compileClientJava` -> 全量 build。
   每一步失败都能立刻定位到"是构建链问题还是代码问题"。


## 二、26.3 的 API：编译器能帮你抓一半，另一半是静默失效

7. **`Screen#render` 在 26.3 不被调用。**
   重写它能编译、能通过一切静态检查，界面就是一片空白、日志什么都不报。
   要重写的是 `extractRenderState(GuiGraphicsExtractor, int, int, float)`。
   〔实测〕这是 26.3 最大的范式变化：从"立即画"改成"描述这一帧"。

8. **网络包的缓冲区类型必须精确。**
   `ByteBufCodecs.STRING_UTF8` 的签名是 `StreamCodec<ByteBuf, String>`。
   写 `StreamCodec<FriendlyByteBuf, X>` 或 `RegistryFriendlyByteBuf` 都会报
   "不存在类型变量O的实例, 以使StreamCodec<...>一致"——这个报错很唬人，实际只是泛型不匹配。
   注册 API 也换了：`PayloadTypeRegistry.clientboundPlay()` / `serverboundPlay()`，
   不是 `playS2C()` / `playC2S()`。

9. **26.3 没有"替换原版名牌"的公共钩子。**
   NeoForge 的 `RenderNameTagEvent` 在 Fabric 侧没有对应物 —— 我逐个扫描了
   fabric-api 全部 jar 的类名，确认没有任何 NameTag 相关事件。
   可行路线只有两条：
   a) 用 `Gizmos.billboardTextOverMob(...)` 在村民头顶"另加"一行（本模组选这个，
      也是原版自己画头顶浮动文字的实现方式）；
   b) 自己写 mixin 改 `EntityRenderer` 的名牌渲染（风险与版本维护成本都高）。
   代价要说清楚：选了 a) 就必须接受"原版名字还在，我们的文字是第二行"，
   以及"客户端没同步到的实体画不出字"（约 5 区块 / 80 格）。

10. **`Gizmos` 是保留式（retained）而非立即绘制。**
    每个 gizmo 变成带过期时间的实例，drain 时把未过期的再画一遍。
    静止目标看不出来；如果每帧为移动目标追加新实例，屏幕上会同时出现 2~3 条历史副本。
    〔实测〕这条在本机另一个工程里真实踩过（表现为"线是好几条，间距随速度变大"）。
    本模组的做法：每帧只提交一次，不做任何累积，所以不存在残影。

11. **`PoiManager#getFreeTickets` 在 26.3 已删除。**
    但床的剩余票数仍然可以拿到：`pm.getDebugPoiInfo(pos)` 返回 `DebugPoiInfo`（可直接为 null，
    **不是 Optional**），取 `freeTicketCount()`。第一次按 Optional 写会编译失败。

12. **村民食物点的来源变了（最容易照抄错的地方）。**
    1.21.1：静态表 `Villager.FOOD_POINTS.get(item) * count`。
    26.3：数据组件 `item.get(DataComponents.VILLAGER_FOOD).nutrition() * count`。
    而 `foodLevel` 依旧是 private int、没有访问器，只能反射。
    `Villager#canBreed()` 的字节码是 `foodLevel + countFoodPointsInInventory() >= 12`
    —— 判定阈值没变，但"怎么数背包"变了。

13. **作息从代码搬到了数据包。**
    26.3 没有 `Brain#getSchedule()`，村民活动由
    `data/minecraft/timeline/villager_schedule.json` 定义，运行时读环境属性：
    `level.environmentAttributes().getValue(EnvironmentAttributes.VILLAGER_ACTIVITY, pos)`。
    关键帧：10 IDLE / 2000 WORK / 9000 MEET / 11000 IDLE / 12000 REST（与旧版一致）。
    想算"还有多久到空闲期"就得自己做一份分段快照 —— 这是把"配置挪进数据包"的典型代价：
    数据驱动的灵活性换来了"代码里不再有权威答案"。

14. **`Level#getGameTime()` 不再公开**，用 `Level#getDefaultClockTime()`。
    连带 `getDayTime()` 也没了；`dayTime = Math.floorMod(getDefaultClockTime(), 24000)`。

15. **`PlayerInteractEvent` -> `UseEntityCallback`（Fabric）。**
    注意要自己判 `level.isClientSide()` 与 `InteractionHand.MAIN_HAND`，
    并且**返回 `InteractionResult.PASS` 而不是 SUCCESS** —— 否则会吞掉原版的"打开交易"。

16. **`ScreenEvent.Init` 没有对应物。**
    往别人的界面（这里是 `MerchantScreen`）里加控件，用
    `ScreenEvents.AFTER_INIT` + `Screens.getWidgets(screen).add(widget)`。
    `ScreenEvents.AFTER_EXTRACT` 这种是**按界面实例**注册的（`afterExtract(screen)`），
    不是全局的那个常量字段 —— 写成 `ScreenEvents.AFTER_EXTRACT.register(...)` 直接编译不过。


## 二之二、同一份代码移植到 NeoForge 26.3 时的真实差异

背景：Fabric 支做完后，用户要求再出 NeoForge 26.3 版（目标实例 `26.3-NeoForge086`，
实跑 NeoForge **26.3.0.86**，而离线缓存里只有 **26.3.0.67-beta** 的编译件，
所以按 0.67-beta 编译、`mods.toml` 声明下界 `[26.3.0.67-beta,)`）。

**结论先行：28 个文件里 17 个完全共用、11 个要改写**。
MC 那一层（`Eval` / `Views` / `StatsStore` / `Cond` / `Lang` / `Json` / 三个界面）一行没改。
差异只在「加载器层」。下面是逐条核对过的（全部 `javap` 读 jar，非记忆）。

17. **`RenderLevelStageEvent` 在 26.3 已经彻底重构，没有 `Stage` 枚举。**
    写 `event.getStage() != RenderLevelStageEvent.Stage.AfterTranslucentFeatures`
    直接编译失败——`getStage()` 和 `Stage` 都不存在。
    26.3 改成**一个阶段一个子类**，监听哪个阶段就监听哪个子类：
    `AfterLevel` / `AfterOpaqueBlocks` / `AfterOpaqueFeatures` / `AfterSky` /
    `AfterTranslucentBlocks` / `AfterTranslucentFeatures` / `AfterWeather` …
    所以处理器签名要写成
    `void onStage(RenderLevelStageEvent.AfterTranslucentFeatures event)`。
    〔读码〕这是本次移植里第一个卡住的点。

18. **`FMLEnvironment.dist` 已改成 `getDist()`。**
    `FMLEnvironment.dist.isClient()` → `FMLEnvironment.getDist().isClient()`。
    字段没了，只剩 `getDist()` 与 `isProduction()`。〔读码〕

19. **`PayloadRegistrar` 要 `RegistryFriendlyByteBuf`，而 `ByteBufCodecs.STRING_UTF8` 是 `ByteBuf`。**
    这是两侧 codec 写法**不能直接搬**的根因：
    - Fabric：`PayloadTypeRegistry` 收 `StreamCodec<ByteBuf, T>`
    - NeoForge：`PayloadRegistrar` 收 `StreamCodec<? super RegistryFriendlyByteBuf, T>`
    直接把 Fabric 版本搬过来 → 「不存在类型变量 O 的实例，以使
    `StreamCodec<ByteBuf,O>` 与 `StreamCodec<RegistryFriendlyByteBuf,T>` 一致」。
    修法用官方提供的提升方法 **`mapStream`**，并**显式写类型见证**：
    ```java
    public static final StreamCodec<RegistryFriendlyByteBuf, Sync> CODEC =
            ByteBufCodecs.STRING_UTF8.<RegistryFriendlyByteBuf>mapStream(b -> b)
                    .map(Sync::new, Sync::json);
    ```
    注意：不写 `.<RegistryFriendlyByteBuf>` 类型见证时，`mapStream` 的类型推断
    仍然失败，报同一个错——这个细节容易再绕一圈。〔实测：这里编译失败过两次〕

20. **客户端发包不是 `PacketDistributor`。**
    `PacketDistributor` 只有 `sendToPlayer` / `sendToAllPlayers` /
    `sendToPlayersInDimension` 等**服务端**方法，没有 `sendToServer`。
    客户端要用 **`net.neoforged.neoforge.client.network.ClientPacketDistributor
    .sendToServer(payload)`**。〔读码〕

21. **HUD：`GuiLayer` + `RegisterGuiLayersEvent`（mod bus）。**
    ```java
    event.registerAbove(VanillaGuiLayers.HOTBAR, id, (g, delta) -> { ... });
    ```
    回调形态与 Fabric 的 `HudElement` 完全一致（`GuiGraphicsExtractor` + `DeltaTracker`），
    所以 HUD 的绘制代码可以整段共用，只有注册方式不同。

22. **按键分类要显式注册。**
    NeoForge 的 `RegisterKeyMappingsEvent` 除了 `register(KeyMapping)`，
    还要 `registerCategory(KeyMapping.Category)`。
    两边都用 `KeyMapping.Category.register(Identifier)`（Fabric）
    或 `new KeyMapping.Category(Identifier)`（NeoForge 侧直接构造也能编过）——
    翻译键都是 `key.category.<namespace>.<path>`，**共用同一份标准语言文件**。〔实测〕

23. **NeoForge 有 `RenderNameTagEvent`，这是它比 Fabric 强的一处。**
    `RenderNameTagEvent.CanRender` 带 `getEntity()` / `getOriginalContent()` /
    `setContent()` / `setCanRender(TriState)`，可以**直接替换原版名牌内容**：
    ```
    event.setContent(Component.literal("#12 ♥ 可繁殖 " + 原版名字));
    ```
    于是头顶只有一行，不会像 Fabric 支那样「原版名字 + 额外一行」。
    Fabric 侧已逐个扫描全部 fabric-api jar，确认**没有任何 NameTag 相关事件**，
    只能用 `Gizmos.billboardTextOverMob` 额外画一行。
    **这是两个加载器在同一功能上的能力差异，要在文档里如实说明。**
    〔读码 + 实测〕

24. **`ScreenEvent.Init.Post` 可以直接加控件。**
    `event.addListener(widget)` —— 不像 Fabric 要绕
    `ScreenEvents.AFTER_INIT` + `Screens.getWidgets(screen).add(widget)`。

25. **两侧的事件入口对照表（本次实际用到的）**

    | 用途 | Fabric | NeoForge 26.3 |
    |---|---|---|
    | 公共入口 | `ModInitializer#onInitialize` | `@Mod` 构造函数注入 `IEventBus` |
    | 客户端入口 | `ClientModInitializer` | 显式注册（本工程由公共入口按 side 分发） |
    | 每 tick | `ServerTickEvents.END_SERVER_TICK` | `ServerTickEvent.Post`（game bus） |
    | 客户端 tick | `ClientTickEvents.END_CLIENT_TICK` | `ClientTickEvent.Post`（game bus） |
    | 玩家登录 | `ServerPlayConnectionEvents.JOIN` | `PlayerEvent.PlayerLoggedInEvent` |
    | 实体加入世界 | `ServerEntityEvents.ENTITY_LOAD` | `EntityJoinLevelEvent`（有 `loadedFromDisk()`） |
    | 生物死亡 | `ServerLivingEntityEvents.AFTER_DEATH` | `LivingDeathEvent` |
    | 右键实体 | `UseEntityCallback`（返回 `InteractionResult`） | `PlayerInteractEvent.EntityInteract`（不取消即可） |
    | 停服 | `ServerLifecycleEvents.SERVER_STOPPING` | `ServerStoppingEvent` |
    | 世界渲染阶段 | `LevelRenderEvents.BEFORE_GIZMOS` | `RenderLevelStageEvent.<阶段子类>` |
    | HUD | `HudElementRegistry.addLast` | `RegisterGuiLayersEvent.registerAbove` |
    | 按键注册 | `KeyMappingHelper.registerKeyMapping` | `RegisterKeyMappingsEvent.register` |
    | 网络注册 | `PayloadTypeRegistry.clientboundPlay()` | `RegisterPayloadHandlersEvent.registrar("1")` |
    | 名牌 | **无** | `RenderNameTagEvent.CanRender` |

26. **事件挂错总线是"构造期直接崩"，不是静默失效（这里我先写错了，被真机打脸）。**
    NeoForge 两条总线：mod bus（注册期）与 game bus（运行期）。
    `RegisterGuiLayersEvent` / `RegisterKeyMappingsEvent` /
    `RegisterPayloadHandlersEvent` / `EntityRenderersEvent` 等都实现了
    **`IModBusEvent`**，只能挂 mod bus。

    **我最初的判断是错的**：以为挂错只是"永远不触发"（那是我按 Fabric 的直觉推的）。
    真机日志打脸——
    ```
    [modloading-worker-0/ERROR]: Failed to create mod instance.
        ModID: villagerbreedingwatch, class ...VbwMod
    java.lang.IllegalArgumentException: Listener for event class
        net.neoforged.neoforge.client.event.RegisterGuiLayersEvent
        takes an argument that is not valid for this bus
    Caused by: java.lang.IllegalArgumentException:
        IModBusEvent events are not allowed on the common NeoForge bus!
        Use a mod bus instead.
        at ...VbwClient.register(VbwClient.java:62)
    [main/FATAL]: Failed to wait for future Mod Construction, 1 errors found
    ```
    行为特征：**整个游戏启动失败**（不是某个功能不生效），
    而且报错点在 `modloading-worker` 线程里，只在 FATAL 汇总行才看出来是致命错误。

    修法：`gameBus.addListener(HUD::onRegisterLayers)` → `modBus.addListener(...)`。

    〔实测〕这类问题**光靠看代码很容易再犯**（我就是在写完这条教训之后犯的），
    所以必须用脚本卡住：`tools/check-bus.ps1` 会解析
    `addListener(Class::method)` 的方法引用、回查方法首参的事件类型，
    命中 IModBusEvent 清单时断言调用方必须是 `modBus`。
    脚本带反证：故意改回 `gameBus` 时它必须报 FAIL（已验证）。

    **判据速查**：拿不准某事件属于哪条总线时，`javap` 看它是否
    `implements net.neoforged.fml.event.IModBusEvent`，不要凭印象。

27. **为了让两侧共用同一份服务端逻辑，抽了三个接口。**
    这是本次移植在架构上的主要收获：
    - `PacketSender`：服务端怎么发一个包（Fabric `canSend`+`send` / NeoForge `PacketDistributor`）
    - `ClientSender`：客户端怎么发一个包（Fabric `ClientPlayNetworking` / NeoForge `ClientPacketDistributor`）
    - `ConfigDirs`：配置目录从哪来（Fabric `FabricLoader` / NeoForge `FMLPaths`）
    抽完之后 `WatchServer`（399 行）与 `ClientHub` 都能两个加载器共用，
    不必为了「一行发送」维护两份扫描器。**这条经验可直接复用到任何双加载器项目。**

28. **入口点位置不同，且都容易静默失效。**
    Fabric：入口点必须写进 `fabric.mod.json`（26.x 不合并 `*-client.entrypoints.json`）。
    NeoForge：入口靠 `@Mod` 注解 + `neoforge.mods.toml` 里的 `modId` 对齐，
    写错注释或 toml 里没有对应 `[[mods]]` 都会导致「模组加载了但什么也不做」。
    两侧都要在自检脚本里断言入口类真的在 jar 里。


## 二之三、总开关的语义：用户说「关掉」就是「别工作」

用户原话：「主开关的作用是关闭所有功能，而不是显示问题，是模组就不工作了。」

这句话点出了一个很典型的**语义错位**：在实现者眼里，「总开关」常常被写成
「多个显示开关里的一个」；但在用户眼里，它是「这个模组还在不在」。

### 错误的写法（本工程真实存在过）

```java
// ClientSettings
public boolean wantTags() {
    return nametags && (enabled || allTags);   // ← 常开能绕过总闸
}

// WatchServer.Prefs
public boolean active() {
    return enabled || allLines || allTags;      // ← 常开能绕过总闸
}
```

后果：用户把总开关关掉，但「常开所有射线」还开着，
于是**服务端仍在每 10 刻扫描全村、客户端仍在画线**。
用户看到的是「我明明关了，它还在跑」——而代码里 `enabled` 确实是 false。

### 正确的语义

总闸必须**优先于**所有其他开关，且不能有任何旁路：

```java
// 客户端：先看总闸
public boolean wantTags()  { return enabled && nametags; }
public boolean wantLines() { return enabled && bedLines; }
public boolean wantRightClick() { return enabled && rightClick; }

// 服务端：总闸是唯一判据
public boolean active()  { return enabled; }
public boolean allMode() { return enabled && (allLines || allTags); }
public boolean allowRightClick() { return enabled && rightClick; }
```

配套的三件事（缺一不可）：
1. **服务端停止扫描**：`active()` 只看 `enabled`，不再为这个玩家计算任何东西
2. **客户端清缓存**：关闸的瞬间 `DATA.clear()`，不等服务端的空快照回来
3. **在途包兜底**：`ClientData.accept()` 里再判一次总闸，丢弃并清空（换开关的一瞬可能有在途包）

### 为什么容易写错

`enabled || allLines || allTags` 这种写法在「让每个开关都能独立工作」的直觉下是**合理的**，
而且它有真实用途：用户可能只想开常开射线、不想开总开关。
但这个直觉把「总开关」降级成了「项目符号」，
而用户对「总开关」的心智模型是「电源」。

**判据**：问自己「用户关掉它时，期望的是什么？」
- 如果是「少看一样东西」→ 它是子开关
- 如果是「这东西别再烦我」→ 它是总闸，必须能切断一切

### 验证方式（可执行）

写一个真值表测试，并且**带反证**：

```bash
java tools/MasterSwitchTest.java
```

- 反证：旧逻辑在「总闸关 + 常开开」时必须表现为「仍在工作」（证明这个 bug 真实存在）
- 正证：新逻辑在总闸关时必须 `wantTags=false && wantLines=false && active=false`

这条测试留在了 `tools/MasterSwitchTest.java`，改总开关语义时先跑它。

### 附带的一个产品决定

「右键打开村民信息」原本是**无条件**的（只要装了模组就有）。
用户要求能关掉，于是加了独立开关 `rightClick`，且**同样服从总闸**：

- `rightClick=false`：右键完全交还原版，交易界面里也不加按钮
- `enabled=false`：即使 `rightClick=true` 也不响应

服务端在 `UseEntityCallback` / `PlayerInteractEvent.EntityInteract` 里判一次，
客户端在 `onUi()` 里再判一次（双保险，防止旧包或时序问题）。


## 三、迁移中"看起来能用、其实没生效"的陷阱

17. **客户端入口点必须写进 `fabric.mod.json`。**
    26.x 的非 remap Loom **不会合并** `src/client/resources/*-client.entrypoints.json`。
    写在那里面等于没写：按键、界面、渲染全都不生效，且没有任何报错。
    〔文档 + 实测〕本工程所有入口点都写在 `fabric.mod.json`，并用自检脚本校验。

18. **`splitEnvironmentSourceSets()` 下，公共代码绝不能 import 客户端类。**
    专用服务端加载到就会 `NoClassDefFoundError`。这类错误只在"别人开服务器"时才出现，
    自己单机测永远测不到。对策是**自动校验**（`check-jar.ps1` 扫 `src/main` 里的
    `net.minecraft.client.` / `...api.client.` 引用），而不是靠记性。

19. **PowerShell 里 `@'...'@` 的 here-string 头后面不能有内容。**
    `@'{ "a": 1 }'@` 一行写完会报 "No characters are allowed after a here-string header"。
    写 JSON 时要么换行，要么直接用 `'...' | Set-Content`。

20. **`robocopy` 复制大缓存不要放前台。** 2.5 GB 会吃掉整个超时窗口；
    放后台任务、完成时收通知，期间继续写代码。

20.1 **公开到 GitHub 前必须先扫"本机痕迹"，而且扫描要包含中文文件名。**
    本次扫出并修掉 3 处：
      - `build.ps1` 里写死某工程目录下的 JDK 25 绝对路径
      - `diag-log.ps1` 里写死实例的 `latest.log` 绝对路径
      - 文档正文里两处提到本机具体目录
    修法是改成"自动探测 + 参数可覆盖"（`-Jdk` → `JAVA_HOME` → toolchain → PATH）。
    〔实测〕扫描时踩了两个小坑：
      a) `git ls-files` 默认把中文名转义成 `\344\275\277...`，
         用 `git -c core.quotepath=false ls-files -z` 才能拿到原始路径；
      b) `Select-String -Path` 对转义路径会报 "Illegal characters in path"，
         于是**这些文件被静默跳过** —— 差点漏掉文档里的路径泄漏。
    结论：扫描脚本必须自己 `Get-ChildItem` 遍历，并显式断言"扫了多少个文件"，
    看到数字对不上就要怀疑。

20.2 **`git push` 被墙时，`gh api` 往往仍然可用。**
    现象：`Test-NetConnection github.com:443` 成功，但 `git ls-remote` 报
    `Recv failure: Connection was reset`；而 `gh api rate_limit` 一切正常。
    区别在于 git 的 HTTPS 走自己的 TLS 栈，不会自动套系统代理；
    `gh` 会读系统代理 / 自己维护 token 通道。
    两条出路：
      a) 给 git 显式配代理：`git config http.proxy http://127.0.0.1:10808`
         （只配 `--local`，不要污染全局）。本次代理一开、配完立刻通。
      b) 实在不通时用 Contents API 逐文件提交（`tools/publish-via-api.ps1`）。
     〔实测〕API 逐文件提交 53 个小文件约 280 KB 完全可行，
     **但它不会形成正常的 commit 链**：每次 PUT 都是一个独立提交，
     history 里会出现 53 条同标题提交，而且与本地仓库不是同一条链。

20.3 **用 API 提交会把"工作区字节"原样存进仓库，换行符不会被规范化。**
    后果：等 git 通道恢复后，`git fetch` 下来会发现十几个文件"有差异"，
    实际用 `git diff --ignore-cr-at-eol` 比对是**零内容差异**，只是 CRLF vs LF。
    看真实大小的办法：`git cat-file -s <ref>:<path>`（差 1 字节通常就是行尾）。
    处理：确认无内容差异后，用本地经过 `.gitattributes` 规范化的版本
    `git push --force-with-lease`，让远端换行符统一。
    **务必先比对文件清单**（`git ls-tree -r --name-only`）确认没有丢文件。

20.4 **强制推送后记得搬 tag。**
    `v1.1.0` 原本指向 API 时代的孤立提交，`--force-with-lease` 只搬分支不搬 tag，
    结果 tag 指向了一个不在 main 历史里的提交（Release 看起来还在，但源码链接会对不上）。
    必须显式处理：
      `git tag -d v1.1.0 && git tag v1.1.0 <新sha> && git push origin v1.1.0 --force`
    这条容易漏，因为**页面上看不出异常** —— 只有点进 tag 才发现。

20.5 **交付 zip 里不要放 `build/` 与 `.gradle-home/`。**
    本工程的 `.gradle-home` 有 2.5 GB（预热的 Loom 缓存），
    `.gitignore` 已排除；发布用的 zip 用 robocopy 的 `/XD` 显式剔除，
    并断言"打包后的体积在几百 KB 量级"，体积异常就是误打包了。


## 四、仍然成立的老经验（1.21.1 时代踩过，26.3 依然适用）

21. **"全量快照 + 增量包"混在同一通道，客户端必须区分"替换"与"合并"。**
    服务端每轮推全量扫描结果，但"点某个村民"只推一个详情包。
    如果客户端每收到一包就整表替换，点开详情就会把全图数据冲掉 ——
    现场表现是"只有我点的那个村民显示"。修法：一律合并 + 时间戳清理，
    只有服务端明确发空快照（所有开关关闭）时才立刻清空。

22. **远处实体没同步时，绘制必须用服务端坐标。**
    客户端只同步约 5 区块内的实体，`level.getEntity(eid)` 对远处村民返回 null。
    如果代码写 `if (ent == null) continue;`，远处的线就永远不显示。
    正确做法：快照里带上服务器侧 x/y/z，没实体就用它画。
    代价是"线会画出来，头顶文字画不出来"——这是引擎边界，要在文档里如实说明，
    不要假装做到了。

23. **两列布局在窄窗口会完全重叠。**
    自绘/手摆位置的设置界面必须按宽度降级成单列，否则用户点到的不是他看到的，
    反馈会是"功能没生效"。判据取 `width >= 420`（GUI 缩放后）。

24. **统计里存 token，不存翻译后的句子。**
    历史记录一旦存了"缺床"，换到英文界面就没法翻译、也没法按原因聚合。
    本模组全部存代码令牌（`NO_BED`、`fail:CODE`、`birth:#N`），显示时才查语言表。

25. **诊断类功能出问题的最大代价，必须是"这一轮没有输出"。**
    所有渲染与统计路径都包 try/catch，错误只记日志。
    宁可少画一帧线，也不能让玩家退出游戏。

26. **"看不见东西"类问题，先加两侧计数日志再猜。**
    服务端 `[VBW] 扫描=N 名村民（常开=… 半径=…）`，
    客户端 `[VBW] 快照 #N：本包 X 名 / 现有 Y 名，常开=…`。
    有这两个数字，一次测试就能定性是"扫描空"、"开关没到位"还是"客户端没画"。
    再把同样的信息搬到 HUD 上（"服务器扫到 K 名"），比反复读日志快得多。


## 五、这次没能验证的部分（别当结论用）

27. **游戏内实跑只走了一半。** 第一轮真机复测暴露了第 0.1 节的溢出 bug
    （"一直等待服务器数据"），已修复并通过：
      - `tools\RegressionTest.java`（9 条断言，含反证）
      - `tools\check-source.ps1`（5 项模式扫描）
      - `tools\check-jar.ps1`（产物完整性）
      - 编译 + 打包 + 安装（哈希一致）
    **但修复后的"真的能扫到并显示"还没有拿到第二轮真机日志确认。**
    复测时请先跑 `tools\diag-log.ps1`，它会把链路断点直接指出来。

28. **`billboardTextOverMob` 的 y 偏移量（本模组用 2）是按参数语义估的**，
    原版对村民用多少没有单独核对。若实机发现文字压在身上或飘得过高，
    只改 `NameTags.java` 里那一个数字即可。

29. **常开模式的性能上界没有实测。** 预算（64 次寻路/轮）+ 600 名上限是保守取值，
    真实村庄规模下的 tick 开销需要实测才能确认。

30. **下界/末地的扫描行为未实机验证。** 0.2 的修复是按"读 jar 内维度 json + 时钟语义"
    推导的（维度时钟恒 0 → 改用 tick 计数），逻辑上已闭环，
    但没有真的在下界待一段时间看日志确认。复测清单里建议加上这一项。

## 六、26.3 → 26.4：全部差异就三处签名（2026-12-10 实测）

### 6.1 三处签名变化

| 位置 | 26.3 写法 | 26.4 写法 |
|---|---|---|
| Fabric `Screen` | `extractRenderState(g, mouseX, mouseY, partialTick)` | `extractRenderState(g)` |
| Fabric `HudElement` | `extractRenderState(g, DeltaTracker)` | `extractRenderState(g)` + `update(DeltaTracker)` |
| NeoForge `RegisterGuiLayersEvent` 图层 | `render(g, DeltaTracker)` | `render(g)` |

鼠标坐标不再走参数，改成 `g.mouseX()` / `g.mouseY()`。

### 6.2 报错长什么样（照着这个反查最快）

```
错误: HUD不是抽象的, 并且未覆盖HudElement中的抽象方法extractRenderState(GuiGraphicsExtractor)
错误: 无法将类 Screen中的方法 extractRenderState应用到给定类型
    需要: GuiGraphicsExtractor
    找到:    GuiGraphicsExtractor,int,int,float
```

看到"需要 1 个参数、找到 4 个参数"就是这一条，别去猜别的原因。

### 6.3 构建链的两条硬约束（26.3 的坐标直接用会失败）

1. **Loom 1.18.4 编不了 26.4**：26.4 的版本 JSON 里 LWJGL 变成
   `3.4.3-mojang-2.15.0` 这种带后缀的版本号，Loom 的
   LWJGL3UpgradeLibraryProcessor 解析时抛
   `NumberFormatException: For input string: "3-mojang"`。
   换成 **Loom 1.19.7**。
2. **Loom 1.19.7 要求 Gradle ≥ 9.8.0**：继续用 9.7.1 会在配置阶段直接失败
   （`requires at least Gradle 9.8.0`）。wrapper 升到 **9.8.1**。

### 6.4 一个结构性教训：双加载器别复制源码

26.3 时代 NeoForge 分支是把 Fabric 源码整棵复制过去的（40 个文件，28 个完全相同）。
结果：26.4 改完 Fabric 之后，NeoForge 那份还是旧签名，编译报错 6 处，
而报错行号指向的是"另一个工程的同一段代码"，很容易改错文件。

现做法（v1.1.2）：NeoForge 用 Gradle `shared` 源集直接编 `../src`，
只保留 9 个胶水文件覆盖。要点：

- `sourceSets.shared.compileClasspath += configurations.compileClasspath`
  （ModDevGradle 的 MC/NeoForge 类路径挂在主配置上，不显式接过来 shared 编不了）
- `compileJava.dependsOn compileSharedJava`
- `jar { from sourceSets.shared.output }`
- 共享代码**不能 import 胶水类**：所以业务代码只认 `ModInfo` / `NetHub` /
  `Payloads`，加载器专属实现放在胶水里。

### 6.5 真机验证（这次的记录，可复用）

两侧都用 `tools/launch-test.ps1` 按版本 JSON 直接拼 java 命令行启动
（离线账号即可），进世界后看日志：

```
[VBW] 村民繁殖观测已加载（公共侧，Fabric）
[VBW] 已发送客户端开关给服务器：{"c":"prefs","enabled":true,...}
[VBW] 收到 VBWTest 的开关：总开关=true ...
[VBW] 扫描=0 名村民（常开=false 半径=48 上限=112 玩家维度=minecraft:overworld）
```

后两行出现 = 网络握手 + 偏好下发 + 周期扫描三条链路都通。
NeoForge 侧的日志前缀会多一层 `[villagerbreedingwatch/]`。

⚠ 踩过：自拼命令行时忘了替换 `${library_directory}` / `${classpath_separator}`，
NeoForge 会报 `Libraries directory is not readable` +
`Your NeoForge installation is corrupted`，看起来像模组元数据写错，
其实是启动器参数没填。


## 七、26.4 → 26.4.1：只有 NeoForge 的 HUD 钩子改名（2026-12-19 实测）

### 7.1 唯一需要改代码的地方

NeoForge 26.4.1 把 GUI/HUD 图层 API 统一改成了 "Hud" 命名：

| 26.4 | 26.4.1 |
|---|---|
| `net.neoforged.neoforge.client.event.RegisterGuiLayersEvent` | `...client.event.RegisterHudLayersEvent` |
| `net.neoforged.neoforge.client.gui.VanillaGuiLayers` | `...client.gui.VanillaHudLayers` |
| `...client.gui.GuiLayer` | `...client.gui.HudLayer` |

方法名与签名没变：`event.registerAbove(Identifier, Identifier, HudLayer)`，
`HudLayer#render(GuiGraphicsExtractor)`。Fabric 侧（`HudElementRegistry`）零改动。

编译报错长这样，照着换类名即可：

```
HUD.java:11: 错误: 找不到符号
import net.neoforged.neoforge.client.event.RegisterGuiLayersEvent;
                                          ^
```

> 这种"类整体改名"是 26.4 → 26.4.1 最容易漏的坑：编译前 grep 旧类名一次，
> 比重读整份 API 文档快。

### 7.2 构建坐标

| 项 | 26.4 | 26.4.1 |
|---|---|---|
| Fabric API | 0.169.2+26.4 | **0.170.0+26.4.1** |
| Loom | 1.19.7 | **1.20.1** |
| Gradle | 9.8.1 | **9.9.3** |
| NeoForge | 26.4.0.0-beta | **26.4.1.3-beta** |
| Fabric Loader | 0.20.1 | 0.20.1（不变） |

LWJGL 仍是 `3.4.3-mojang-2.15.0`（所以 Loom 仍不能用 1.18.4）。

### 7.3 真机验证（26.4.1）

Fabric、NeoForge 两个 26.4.1 实例都用 `tools/launch-test.ps1` 进存档：

```
[VBW] 村民繁殖观测已加载（公共侧，Fabric / NeoForge，side=CLIENT）
[VBW] 收到 VBWTest 的开关：总开关=true ...
[VBW] 扫描=1 名村民（常开=false 半径=48 上限=112 玩家维度=minecraft:overworld）
```

日志里没有来自本模组的异常。

⚠ 两个小坑：
1. **NeoForge 的 stdout 重定向日志是 GBK**（Windows 控制台代码页），
   用 PowerShell 的 `Select-String -Encoding utf8` 搜中文会漏；用
   `[System.Text.Encoding]::GetEncoding(936)` 读。
2. **不要和用户正在跑的游戏抢同一个实例的 `logs\latest.log`**：
   游戏进程会锁住日志文件，后来的进程只能写到自己的 stdout；
   做完测试恢复 `config\villagerbreedingwatch\client.json`
   （测试时临时改过 `enabled` / `hud`）。

