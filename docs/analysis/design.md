### 6. 添加歌曲（文件夹 / 文件 / 扫描结果分类）

**入口**
- 曲库空态页（`home_page.dart` 的 `_EmptyLibraryView`）：大按钮「添加歌曲 / 扫描本地音乐」（打开 SAF 目录选择器）、「扫描本地音乐」（可读权限 + MediaStore）、「添加文件」（多选 audio/*）；下方说明支持格式，并提示可把歌曲复制到 `Music/` 后扫描。
- 曲库工具栏：`+`「添加歌曲」菜单（添加文件夹（推荐）/ 添加文件）与刷新图标「扫描本地音乐」；扫描/添加进行中工具栏刷新图标变为进度圈，页面顶部显示状态条（`正在扫描本地音乐…` 等），相关按钮禁用。
- 首次进入且曲库为空时自动请求一次权限并扫描（`autoScanOnEmptyLibraryProvider`，`flutter test` 下默认关闭、`ui_features_test.dart` 里 override 为 true 验证；切 Tab 回来不重复触发）。

**实现**
- 原生通道 `io.github.wadvcode.wplayer/folder`（`MainActivity.kt` 的 `registerFolderChannel`）：
  - `pickAndScanTree`：`ACTION_OPEN_DOCUMENT_TREE` + `FLAG_GRANT_READ_URI_PERMISSION|FLAG_GRANT_PERSISTABLE_URI_PERMISSION`，结果里对 tree URI 调 `takePersistableUriPermission`（不支持持久化的提供方忽略）；工作线程里用 `DocumentsContract.buildChildDocumentsUriUsingTree` + `Document.COLUMN_DOCUMENT_ID/MIME_TYPE` 递归（跳过隐藏项、循环与超过 12 层），按扩展名 `mp3/flac/m4a/aac/ogg/opus/wav/wma/ape` 过滤。不依赖 `File.listFiles()`，所以 Android 13+ 上也能读 `Android/data` 下的 QQ/微信 下载目录。
  - 每条音频用 `MediaMetadataRetriever` 读标题/歌手/专辑/曲目号/时长（`setDataSource(path)` 或 `setDataSource(context, contentUri)`），失败时标题回退为去扩展名的文件名；`externalstorage` 提供方可映射到真实路径（`primary:` → `/storage/emulated/0`，其它卷 → `/storage/<vol>`，文件必须存在），否则 `path` 用文档 `content://` URI。曲库按 `path` 唯一键 upsert，重复选同一目录/文件不会产生重复行。
  - `pickAudioDocuments`：`ACTION_OPEN_DOCUMENT`、`audio/*`、`EXTRA_ALLOW_MULTIPLE=true`，逐个 `takePersistableUriPermission` 并按扩展名 / MIME 过滤后读元数据。
  - 原生层单线程 `Executors.newSingleThreadExecutor()` 做遍历与标签读取，结果回主线程 `result.success({uri, entries})`；用户取消返回 `null`；异常回 `PlatformException`（`PERMISSION_DENIED` / `SCAN_FAILED` / `UNAVAILABLE` 等）。
- 原生 `io.github.wadvcode.wplayer/media_store` 通道新增 `permissionsPermanentlyDenied`（未授权且 `shouldShowRequestPermissionRationale` 为 false）与 `openAppSettings`（`ACTION_APPLICATION_DETAILS_SETTINGS`）；权限仍是 `READ_MEDIA_AUDIO`（API 33+）/ `READ_EXTERNAL_STORAGE`（≤32），未新增任何权限。
- Dart（`lib/data/repositories/library_scanner.dart`、`scan_types.dart`）：`MediaLibrary.querySongs` 对 `MissingPluginException` / `PlatformException` 抛出 `ScanChannelException` 而不是吞掉；`LibraryScanner.scanWithResult()` 返回 `ScanResult`：`ScanSuccess(count)`（0 首也是成功）、`ScanFailure(noPermission | permissionPermanentlyDenied | channelError, message)`，`reason` 给出中文原因；旧 `scan()` / `scanWithPermission()` 保留兼容。`PermissionGateway` 抽象让测试注入假权限；`rowsFromFolderPick` 把原生条目转成 `TracksCompanion`（标题空回退文件名、跳过空路径）。
- `LibraryScanner` 里的纯 Dart 工具（`lib/data/repositories/audio_file_scanner.dart`）：`isSupportedAudioFile / audioExtensionOf` 扩展名过滤、`listAudioFilesRecursive` 递归（跳过隐藏项与不可读目录）、`readAudioFileMetadata` 用 `audio_metadata_reader` 读标签并在解析失败/格式不支持时回退标题 = 文件名、时长 0。`addLocalFiles / addLocalDirectory` 用于真实路径（桌面/测试或未来原生返回真实路径时）。
- 播放：`PlayerService.setQueue` 对 `content://` 曲目用 `AudioSource.uri`，其它用 `AudioSource.file`，SAF 文档 URI 可直接播放。
- 状态（`lib/state/library_provider.dart`）：`FolderPicker` 抽象 + `folderPickerProvider`（默认 `NativeFolderPicker`）；`LibraryNotifier.scan()` 返回 `ScanResult`，`pickFolder() / pickFiles()` 返回 `AddSongsResult`（`AddSongsCanceled / AddSongsSuccess(count) / AddSongsFailure(message)`），成功后刷新曲库。
- 提示：`home_page.dart` 的 `_handleScanResult / _handleAddResult`：成功 >0 显示「已扫描/已添加 N 首曲目」；0 首明确提示“没有找到音乐”并给出可选文件夹/复制到 Music 的指引；权限失败提示「未获得读取音频的权限」/「已被永久拒绝…」并带「去设置」SnackBarAction；通道异常显示「扫描通道异常（code）…」并同样带「去设置」；SAF 失败显示原因与替代方案；用户取消不提示。
- 依赖：`file_picker`（13.6.3，按任务要求加入，Android 实现为 `android_file_picker`）、`permission_handler`（13.1.1，本地缓存已有）、`audio_metadata_reader`（1.8.1，纯 Dart）。`permission_handler_android` 要求 compileSdk 37，`android/app/build.gradle.kts` 已把 `compileSdk` 设为 37、`minSdk = 24`；`android/gradle.properties` 未改。注：v13 的 `file_picker` 在 Android 上 `getDirectoryPath` 返回的是 tree URI 且为 deprecated，实际实现走的是与任务方向一致的原生 `ACTION_OPEN_DOCUMENT_TREE` + persistable URI + `DocumentsContract` 遍历 + `MediaMetadataRetriever`。
- 测试（`flutter test` 共 61 项）：
  - `test/add_songs_test.dart`：扩展名过滤（大小写、非音频、无扩展名）、目录递归（嵌套、隐藏项、maxDepth、真实目录入库去重）、元数据回退（损坏文件 / 不存在文件 / SAF 条目空标题 → 文件名、content URI 入库去重）、扫描错误分类（拒绝权限、永久拒绝、MissingPluginException、PlatformException、权限阶段异常、ScanSuccess(0)、SAF 通道失败/取消）。
  - `test/add_songs_ui_test.dart`：空态大按钮存在、点击触发目录选择并入库、自动扫描、添加文件、工具栏菜单「添加文件夹/添加文件」、扫描 loading 与成功数量、无权限/永久拒绝/0 首/SAF 失败/取消 的提示与「去设置」。
  - `test/media_store_test.dart`、`test/ui_features_test.dart`：适配新通道与新按钮 tooltip（`扫描本地音乐`），后者新增自动扫描与不重复触发两项。
- 未验证（无 Android 真机）：SAF 选择器实际弹窗与 persistable 授权、`Android/data` 下 QQ/微信 目录的 DocumentsProvider 遍历、`MediaMetadataRetriever` 真实标签/时长、`content://` 曲目经 ExoPlayer 播放、`openAppSettings` 跳转。单测覆盖了无原生端时的降级路径：无原生端时点「扫描本地音乐」会返回 `channelError`（0 首场景也显示失败提示）。
- 遗留（已在第 8 节完成）：选中的 SAF 目录当时不会持久保存用于“刷新时重新扫描”——第 8 节已新增 `saf_folders` 表与设置页管理，刷新/扫描时合并重扫 MediaStore 与已保存 SAF 目录，权限被撤销的目录自动移除；真实路径扫描/元数据读取与大文件类工作已移到 `Isolate.run`。仍存在的边界：SAF 条目若映射不到真实路径则以 `content://` 入库并依赖持久化读取权限；`file_picker` / `permission_handler` 仍未被 Dart 侧直接调用（Android 走自建原生通道），后续可清理。

### 7. 品牌图标（logo / 启动图标 / 应用内统一）—— 音乐主题·亮色重设计

**为什么重做**
- 旧版是深色 `#0B0E12` 底 + 青蓝渐变「小写 w」图形。4x 下对比度虽有约 8:1，但在桌面 18dp 小尺寸 + 深色壁纸/深色桌面底色下几乎融成一块色斑，用户反馈真机桌面图标「一团黑、看不见图形」；旧前景又只占 108dp 画布的一小块，部分启动器裁切后更暗。
- 新方案改为**亮底深图**：亮青蓝渐变背景（沿用品牌青蓝 `#29B6F6 / #4DD0E1` 为主，左上角加深一档 `#1EA8F5` 提升明度层次），主体用墨蓝 `#0B1A2A`，在任何屏幕亮度、任意启动器裁切形状（圆形/水滴/方形/圆角）下都保持高对比。

**设计**
- 概念：**黑胶唱片 + 唱片标 + 音符 + 声波**，一眼可读的本地音乐播放器。1024 坐标系自绘矢量（原创，无第三方素材），`assets/branding/wplayer_logo.svg` 与 `tool/render_brand_icons.py` 坐标一一对应：
  - 画布 1024x1024，圆角方形 r=224；背景对角渐变（左上 -> 右下）`#1EA8F5 (0) -> #29B6F6 (0.48) -> #4DD0E1 (1)`，左上叠加极淡白色柔光（径向 14% -> 0，仅用于层次）；
  - 黑胶唱片：圆心 (512,512)，半径 320，墨蓝 `#0B1A2A`，带柔和投影（dy=26、blur=40、墨蓝 38% 透明，PNG/SVG 都有）让唱片从亮底「浮」起来；
  - 唱片纹路：3 条同色系高光弧（`#2E547A`，半径 286/250/214，线宽 16/12/10，仅左上 170°->330°，透明度 0.95/0.80/0.62），小尺寸下退化为两条清晰圆环，不抢音符；
  - 唱片标：圆心 (512,512)，半径 150，亮色对角渐变 `#9CF5FF -> #4DD0E1`，与墨蓝唱片形成 9.6~14.2:1 的强对比；
  - 音符：墨蓝 `#0B1A2A` 的「连梁八分音符」——左音头 (458,556) rx36、右音头 (572,530) rx36（ry=0.74rx，旋转 -18°），两根竖干（宽 19，x 中心 478/592，顶 428，底 542），顶部连梁高 44、右端上扬 26；音符完全落在唱片标内（最远点距圆心 141.8 < 150）；
  - 声波：唱片左右各一条圆头弧，圆心 (512,512) 半径 420，角度 140°->220° 与 -40°->40°，线宽 52（半宽 26）；整体外接 x∈[164,860]、y∈[216,808]，离画布边 ≥164（占比 68% 居中）；
  - 单色版：同样几何纯白 `#FFFFFF` 透明底——白色唱片 + 挖空唱片标环 + 白色音符 + 白色声波弧，用于通知栏小图标与 Android 13+ 主题图标 monochrome 层。
- 对比度（WCAG 相对亮度计算）：墨蓝 `#0B1A2A` 对背景三档 `#1EA8F5/#29B6F6/#4DD0E1` 分别为 **6.67 / 7.63 / 9.56 : 1**，对唱片标 `#9CF5FF/#4DD0E1` 为 **14.15 / 9.56 : 1**，全部 ≥ 4.5:1；旧版深色底 `#0B0E12` 与青蓝前景约 8.4:1，但深底在深色桌面上失去外轮廓、且低明度前景在缩到 18dp 后与深底混在一起。
- 源文件：`assets/branding/wplayer_logo.svg`（可编辑矢量源，1024x1024，SVG 为直角画布，圆角由外层 clipPath 在完整图里裁剪、Flutter 侧由 `BrandBackdrop` 提供圆角）。

**栅格化脚本**
- `tool/render_brand_icons.py`（Pillow，彩色 3x~4x 超采样，可重复运行；几何常量与 SVG 一一对应）：
  `python tool/render_brand_icons.py`
  生成：
  - `assets/branding/wplayer_logo.png`（1024，亮色圆角方形完整图，关于弹窗 / 空态 / 关于说明）
  - `assets/branding/wplayer_mark.png`（512，透明底彩色 mark：唱片 + 唱片标 + 音符 + 声波弧）
  - `assets/branding/ic_stat_wplayer.png`（24，纯白单色透明）
  - `res/drawable-nodpi/wplayer_mark.png`（384，彩色透明底 mark，启动页与 `@drawable/wplayer_mark` 默认图标用）
  - `res/drawable-nodpi/ic_stat_wplayer.png`（24，纯白单色，通知栏）
  - `tool/gen_adaptive_foreground.py`：由上述 1024 几何常量生成 `res/drawable/ic_launcher_foreground.xml` 与 `res/drawable/ic_launcher_monochrome.xml`（绝对 M/L/C/Z、108dp 坐标，缩放 0.05859375、平移 24，外接 60dp 居中），改几何后重跑即可。
  - `tool/AndroidVectorPreview.java`：离屏渲染/校验 VectorDrawable（见「Android 资源」末尾），可选 `bg`（亮色渐变底 + 72dp 可见圆）与 `safe`（66dp 安全区框）叠加。
  - `res/mipmap-{m,h,xh,xxh,xxxh}dpi/ic_launcher.png`（48/72/96/144/192 旧版亮色圆角图标，API 24/25 与部分启动器兜底）

**Android 资源**
- 自适应图标：`res/mipmap-anydpi-v26/ic_launcher.xml`
  - `<background android:drawable="@drawable/ic_launcher_background"/>`：`res/drawable/ic_launcher_background.xml` 为 108dp vector 亮青蓝对角渐变（`#1EA8F5 -> #29B6F6 -> #4DD0E1`，`aapt:attr` 内联 `<gradient>`）；`res/values/colors.xml` 的 `ic_launcher_background` 同步改为亮色兜底 `#29B6F6`（`wplayer_background` 仍为 `#0B0E12`，启动页/应用深色基底不变）。
  - `<foreground android:drawable="@drawable/ic_launcher_foreground"/>`：`res/drawable/ic_launcher_foreground.xml`，108dp 画布 / viewport 108，**由 `tool/gen_adaptive_foreground.py` 生成**（勿手改）：1024 品牌几何整体缩放 **0.05859375**（1024 → 60dp）、平移 **(24,24)**，图形外接 **[24,84]dp**（圆心 (54,54)，声波弧最外沿 27.87~80.13dp、唱片 35.25~72.75dp、唱片标 45.21~62.79dp），落在居中 66dp 安全区 [21,87] 内并留 ≥3dp 余量，72dp 圆形可见区 [18,90] 内留 ≥6dp，圆角方形/水滴裁切也不会碰到图形。所有路径都是已换算到 108dp 坐标的绝对 `M/L/C/Z` 命令（无 `<group>` 变换、无 `a/A` 圆弧）：**旧版根因**是手写的相对弧 `M192,512 a320,320 0 1,1 0.001,0 Z` / `M362,512 a150,150 …` / 声波 `A420,420 …` 在 Android `VectorDrawableUtils.cpp` 的 `arcTo` 里 sweep 方向与 SVG 相反（`sweep==0` 被当作顺时针）且相对圆弧落在相对 `moveTo` 之后坐标错位，唱片与唱片标只画出了错误位置的小块/被放大裁到上半部分，声波弧只剩一截（旧 `@drawable/ic_launcher_foreground_tint` 引用已不存在，现无此引用，也无 `autoMirrored`/`tint`/`fillType` 兼容问题；`fillType="evenOdd"` 仅 monochrome 使用）。现在声波弧与唱片纹路弧是填充轮廓（M/L/Z 折线+圆头），唱片/唱片标用 4 段三次贝塞尔整圆（M/C/Z，不依赖圆弧命令）；唱片标渐变用 `aapt:attr` 内联 `<gradient>`（start (47.785,47.785) → end (60.215,60.215)，#9CF5FF → #4DD0E1）；只有墨蓝图形（声波弧 + 唱片 + 纹路高光弧 + 唱片标渐变 + 音符），背景由 `drawable/ic_launcher_background.xml` 提供亮青蓝渐变。
  - `<monochrome android:drawable="@drawable/ic_launcher_monochrome"/>`：`res/drawable/ic_launcher_monochrome.xml`，纯白单色矢量（同样由 `tool/gen_adaptive_foreground.py` 生成，与前景同一套几何/缩放/平移，全部绝对 M/L/C/Z）：白色声波弧（填充轮廓）、`fillType="evenOdd"` 的「唱片 + 挖空唱片标环」（外圈顺时针、内圈逆时针两个整圆子路径）、白色音符（两竖干 + 连梁 + 两音头，音头为 64 边形椭圆），用于 Android 13+ 主题图标，不再把彩色前景复用作 monochrome。
- `AndroidManifest.xml`：`android:icon` 与 `android:roundIcon` 均指向 `@mipmap/ic_launcher`（未改）；**`android:label="知音阁"`**（仅改桌面/启动器显示的安装名；早期版本曾临时显示 `Player`，后按需求定名为「知音阁」并重新打包验证桌面截图。应用内 `WPlayerApp.title`、AppBar 标题、关于弹窗 `kAppName = 'wPlayer'`、包名 `io.github.wadvcode.wplayer`、版本号与品牌文案均未改；`res/values/strings.xml` 不存在，无 app_name 被引用）。
- 图标验证：`tool/gen_adaptive_foreground.py` 重新生成后，可用 `tool/AndroidVectorPreview.java`（Android Studio 的 `vectordrawable.PathParser` 解析 + 与 AOSP `VectorDrawableUtils.cpp` 相同的 M/L/C/Z 绘制，arc 直接报错）离屏渲染并与 66dp 安全区/72dp 可见圆叠加检查；最终以模拟器（MuMu，Lawnchair，1440×2560@544dpi）安装 `app-arm64-v8a-release.apk` 后桌面截图为验收。
- 自适应图标真机根因备忘：`VectorDrawable` 的 `A/a` 圆弧 sweep-flag 与 SVG 相反，且 Android 对 `strokeLineCap` 端点/零长度子路径较敏感，手写 SVG 风格 `d` 不可靠；任何改图标几何的改动都应走 `tool/gen_adaptive_foreground.py` 重新生成并离屏渲染核对。
- 启动页：`res/drawable/launch_background.xml` 与 `drawable-v21/launch_background.xml` 保持 `@color/wplayer_background`（`#0B0E12`）深色背景 + 居中 `@drawable/wplayer_mark`（现为彩色新 mark PNG，不再放纯深色图形）；`values/styles.xml` 与 `values-night/styles.xml` 深色启动主题保持不变。
- 通知小图标：`AudioServiceConfig.androidNotificationIcon = 'drawable/ic_stat_wplayer'`（`lib/services/audio/player_service.dart`），资源为纯白单色新图形（唱片 + 挖空标环 + 音符 + 声波弧）。

**应用内**
- `lib/ui/widgets/brand_logo.dart`：
  - `BrandLogo(size)`：真机用 `wplayer_logo.png`（自带亮色圆角底）；`flutter test` 进程（`FLUTTER_TEST`）改用 `SvgPicture.asset(wplayer_logo.svg)` 叠在同一份 `BrandBackdrop` 上（SVG 源是直角画布，圆角亮底由 `BrandBackdrop` 提供，与 PNG 视觉一致）。外层 `Semantics(label: 'wPlayer logo')`。
  - `BrandMark(size=44)`：透明底彩色 `wplayer_mark.png`（测试用 SVG）+ `BrandBackdrop` 亮色圆角底——应用页面是深色底，透明底墨蓝 mark 直接放上去会看不清，所以统一垫一层与图标同款的亮青蓝渐变底（`#1EA8F5 -> #29B6F6 -> #4DD0E1`，圆角 `224/1024 * size`）；原来自绘的深色背景已不存在。
  - `BrandBackdrop`：亮青蓝渐变圆角底组件（`LinearGradient` + `Clip.antiAlias` + `Container`，无第三方依赖）。
  - `AboutWPlayerDialog` / `showAboutWPlayerDialog`：logo + wPlayer + 版本 1.0.0 + 说明文案改为「本地音乐播放器 / 青蓝唱片 · 本地声场」；版本常量与 pubspec `1.0.0+1` 一致。
- `pubspec.yaml`：`flutter_svg` 与 `assets/branding/` 注册保持（未改）。
- 空态/占位（自动换新资源，布局未改）：曲库空态 / 我的歌单空态 / 最近播放空态 / 我的歌单详情空态 `BrandLogo(88)`、均衡器不可用 `BrandLogo(72)`、正在播放无曲目 `BrandLogo(96)`、迷你播放条无封面 `BrandMark(44)`。

**测试**
- `test/ui_features_test.dart`「品牌图标」组 7 项全部保持通过（空态 logo、关于弹窗、迷你播放条 mark 占位、我的歌单详情空态），只断言 `BrandLogo` / `BrandMark` / `SvgPicture` 类型与文字，不依赖文件名或像素尺寸；`flutter test` 共 68 项通过、`flutter analyze` 0 error / 0 warning（仅剩 Flutter 模板 `material.dart` 弃用 info）。
- `flutter build apk --release --split-per-abi --obfuscate --split-debug-info=symbols` 成功（compileSdk 37、release lint 关闭、debug 签名、`kotlin.incremental=false` 均未改）。
- 遗留：真机上的自适应图标裁切形状（圆形/水滴/方形）与 Android 13+ 单色主题图标、启动页居中彩色 mark、通知栏纯白小图标的实际观感仍需真机目检；`BrandLogo`/`BrandMark` 真机用 PNG、测试用 SVG，两条渲染路径的一致性依赖 SVG 与 `tool/render_brand_icons.py` 几何保持同步（本次已逐项对齐：底色 3 档、唱片 r320、纹路 286/250/214、唱片标 r150、音符竖干/连梁/音头、声波弧 420±26）。

### 8. 第二轮功能扩展（专辑/歌手、播放模式、搜索批量、队列持久化、歌词、外观、SAF 持久化与性能）

**应用名 / 包名**
- 桌面/启动器显示名定为 **「知音阁」**（`AndroidManifest.xml` 的 `android:label="知音阁"`）；应用内标题/关于弹窗 `wPlayer`、版本号与品牌资源均保持不变。
- **包名（`applicationId`）、`namespace` 与代码包统一为 `io.github.wadvcode.wplayer`**（`MainActivity.kt` 位于 `android/app/src/main/kotlin/io/github/wadvcode/wplayer/`，`android:name=".MainActivity"` 解析为 `io.github.wadvcode.wplayer.MainActivity`）；MethodChannel 名称也统一使用 `io.github.wadvcode.wplayer/*`。
- 代价：设备上作为全新应用安装（与旧包名并存、多一个图标），私有数据目录为 `/data/data/io.github.wadvcode.wplayer`，曲库/设置需重新扫描、重新授权文件夹。
- 以 `tool/build_release.ps1` 重新打 split-per-abi release，`adb install -r` 安装后桌面截图验收名称为「知音阁」。

**1) 专辑 / 歌手详情页与曲库入口（`home_page.dart`、`album_detail_page.dart`、`artist_detail_page.dart`、`album_tile.dart`、`library_provider.dart`、`library_repository.dart`）**
- 曲库子视图切换 `歌曲 / 专辑 / 歌手`（`_LibrarySection`，始终显示 ChoiceChip，切回不受筛选状态影响）；搜索框对三个视图共用关键词，专辑/歌手视图显示匹配数量。
- 专辑网格 `albumGroupsProvider` / `albumsProvider` 按 `albumId`（缺失时回退专辑名）聚合曲目数、歌手（多歌手显示「多位艺人」）与封面键；点击进入 `AlbumDetailPage`：大封面、曲目数与总时长、`播放全部`、曲目列表（`TrackListView`）。
- 歌手列表 `artistGroupsProvider` / `repo.tracksByArtist` 按歌手聚合并按曲目数/名称排序，显示曲目数与专辑数；点击进入 `ArtistDetailPage`：圆形封面占位、横向专辑条 `AlbumStrip`（可跳专辑详情）、`播放全部` 与全部曲目。

**2) 播放模式与睡眠定时器（`domain/models/play_mode.dart`、`player_provider.dart`、`now_playing_page.dart`）**
- `PlayMode { order, loopAll, loopOne, shuffle }`，`nextIndex` 实现顺序到尾停止、列表循环、单曲循环、随机（尽量不重复当前曲）；`PlayerNotifier.cyclePlayMode()` 与 `hasNext`；兼容旧 `toggleShuffle()`；模式写入 `player_state.loop_mode`，启动恢复。
- 正在播放页播放模式胶囊按钮（顺序播放 / 列表循环 / 单曲循环 / 随机播放）循环切换并同步给播放服务。
- 睡眠定时 chip：`SleepTimerNotifier` 支持 关闭 / 5 / 15 / 30 / 60 分钟，倒计时显示 `分:秒 后暂停`，到点调用播放器暂停并清除；重新打开选项面板可切换或关闭，页面销毁时自动取消定时器。

**3) 搜索、格式筛选与长按多选批量操作（`search_provider.dart`、`batch_provider.dart`、`home_page.dart`）**
- 搜索框按标题 / 歌手 / 专辑 / 文件名（大小写不敏感）即时过滤；提交搜索写入搜索历史（`kSettingSearchHistory`，去重、最多 8 条、可持久化/恢复/删除/清空），清空搜索框后展示「最近搜索」ActionChip，点击回填并筛选。
- 格式筛选行：`全部类型` + 曲库实际出现过的扩展名（`libraryExtensionsProvider`，排序稳定），与搜索组合为 `LibraryFilter`；无结果提供「清除筛选」同时清空搜索与格式条件。
- `SelectionNotifier` + 长按曲目进入多选：AppBar 显示 `已选择 N 首`、`全选/取消`（全选一次，再次点击取消全部）、`取消选择`；底部批量操作栏 `加入我的歌单`（先等待 `playlistsProvider.future` 加载再选择目标歌单，支持新建，跳过重复并提示跳过数量）、`加入队列`（队空时直接成为当前队列）、`下一首播放`（插到当前曲目之后）。

**4) 队列持久化与“继续播放上次曲目”（`player_provider.dart`、`library_repository.dart`、`home_page.dart`、`recent_provider.dart`）**
- `player_state` 保存队列曲目 id 列表、当前索引、进度毫秒、播放模式；`restoreLastSession()` 在首页首帧调用一次：按 id 还原有效曲目（缺失 id 自动过滤，全缺失时重置为空），恢复当前曲目、队列、模式与进度（seek），**不自动播放**；迷你播放条立即可见，点击进入正在播放页继续。
- `PlayerNotifier` 在切歌/队列变化/播放模式变化时写回状态，并通过 debounce 保存进度；播放开始时写 `recent_plays`。
- 最近我的歌单项可点击直接起播并进入正在播放页；`RecentPlaysNotifier.refresh()` 在 `ref.mounted` 检查后才写 state，避免 provider 释放后的异步竞态。

**5) 歌词显示（`domain/models/lyrics.dart`、`lyrics_provider.dart`、`now_playing_page.dart`）**
- `parseLrc` 支持多时间戳行 `[00:12.34][01:02.50]xxx`、毫秒 2/3 位、`mm:ss:xx` 变体、`[offset:±ms]`、BOM、CRLF、元信息行忽略、空行与纯文本行容忍。
- `LyricsLoader` 优先级：同名 `.lrc` 文件（编码回退 UTF-8/GBK，`Isolate.run` 读取解析）> 内嵌歌词（`audio_metadata_reader` 读取，测试与 SAF 条目可用曲目自带 `embeddedLyrics`）> 无歌词；来源标签 `本地 .lrc` / `内嵌歌词`。
- 正在播放页歌词开关（`歌词` / `关闭歌词` tooltip）：歌词列表按进度 `currentLyricIndexProvider` 自动滚动并高亮当前行（`FontWeight.w700` + 强调色），点击任意歌词行 seek 到该行时间；无歌词显示「暂无歌词」与同名 `.lrc` 提示。

**6) 主题 / 强调色与正在播放视觉（`settings_provider.dart`、`app_theme.dart`、`app.dart`、`now_playing_page.dart`、`settings_page.dart`）**
- `AppearanceNotifier` 持久化 `themeMode`（跟随系统 / 深色 / 浅色）与 `accent`（`AccentPreset`：青蓝 / 霓裳紫 / 珊瑚橙 / 翡翠绿 / 玫红，含主色、亮色、暗色三档）；`WPlayerApp` 监听并即时重建 `ThemeData`，`accentColorProvider / accentLightColorProvider / accentDimColorProvider` 供各页面改造。
- 设置页「外观」区：主题模式 ChoiceChip、强调色块与 `当前：X · Y` 摘要；设置存于 `app_settings`（`DbSettingsStore`），跨会话恢复。
- 正在播放页：有封面时背景为专辑封面高斯模糊铺满并压暗（`_NowPlayingBackground` + `ImageFiltered(blur 48)`，整块 `RepaintBoundary` 隔离避免高频重绘），无封面回退 `_GradientBackground` 强调色渐变光晕；主封面为居中大方形圆角封面（16dp 圆角 + 双层阴影，`_AlbumArtCover` → `CoverArtwork`），Hero 与迷你条共享；旧黑胶转盘 `_SpinningDisc` / `AnimatedRotation` 已移除。

**7) SAF 持久化、Scan/元数据 Isolate 化与分页懒加载（`library_provider.dart`、`library_repository.dart`、`library_scanner.dart`、`audio_file_scanner.dart`、`settings_page.dart`）**
- 新增 `saf_folders` 表；`pickFolder` 成功后保存 tree URI 与展示名（`Music/MySongs` 等）；`savedFoldersProvider` 供设置页「已授权的文件夹」展示与移除（`forgetSavedFolder` 只移除保存项、不删已入库曲目）；`SafFoldersRevisionNotifier` 作为重读信号，避免在 `LibraryNotifier` 内 invalidate 依赖自身的 provider 触发 Riverpod 循环依赖。
- `scanAll()` 保留 MediaStore 扫描并合并重扫所有已保存 SAF 目录：权限被撤销（返回 null）的目录自动移除；单个目录异常（`PROVIDER_ERROR` 等）跳过且不影响其它目录；MediaStore 失败但 SAF 有新增时仍返回 `ScanSuccess(SAF 数)`，两者都失败返回 MediaStore 失败原因。
- `library_scanner.dart` / `audio_file_scanner.dart` 中目录遍历与元数据转换、MediaStore 行转换、本地文件批量元数据读取均通过 `Isolate.run` 在后台 isolate 执行；歌词文件读取/解析同样走 `Isolate.run`。
- 曲库分页：`libraryPagingProvider` 每页 `kLibraryPageSize = 50` 首，首屏只暴露前 50 首，列表滚动到接近底部 400px 时 `loadMore()` 追加下一页；有筛选条件时直接展示完整筛选结果。
- 设置页同时提供「清空搜索历史」。

**测试与验证（本轮收尾）**
- 新增测试文件：`test/library_groups_test.dart`、`test/player_modes_test.dart`、`test/lyrics_test.dart`、`test/search_batch_test.dart`、`test/settings_saf_test.dart`、`test/features_ui_test.dart`；原有 `widget_test.dart`、`ui_features_test.dart`、`add_songs_test.dart`、`add_songs_ui_test.dart`、`player_recent_test.dart`、`media_store_test.dart`、`equalizer_provider_test.dart` 全部保持通过。
- `flutter test` 共 **132 项**全部通过；`flutter analyze` **0 error / 0 warning**（仅剩 Flutter 模板 `material.dart` 弃用与 `onReorder` 弃用 info）。
- 本轮同时修掉的真实缺陷：SAF 目录移除/重扫时 `savedFoldersProvider` 循环依赖；`RecentPlaysNotifier.refresh` 释放后写状态；专辑/歌手子视图下隐藏子视图切换 chip 无法切回；多选选中背景 `ColoredBox` 包 `ListTile` 触发 Flutter 断言（改用 `Material` 承载）；批量加入我的歌单未等待 `playlistsProvider` 加载导致我的歌单列表为空。
- 签名保持 debug key（未生成也未提交 keystore）；release 签名步骤见 `README.md`。

### 9. 播放崩溃修复（release 资源收缩丢 PNG → 通知无小图标）与媒体通知/系统媒体卡片补齐

**现象与根因**
- MuMu（Android 15）实测：点播放起播即崩溃，`adb logcat` 里 `audio_service` 起前台通知时 FATAL `IllegalArgumentException: Invalid notification (no valid small icon)`，进程被杀、播放停止；系统媒体卡片（MediaSession）为空是该崩溃的连带后果。
- 对比解包：debug APK `res/` 有 58 张 PNG；release（app-arm64-v8a-release.apk）只剩 6 张混淆短名 PNG（`res/9w.png`、`FS.png` 等，全部是 mipmap 启动图标兜底），`res/drawable-nodpi/ic_stat_wplayer.png`（通知小图标）与 `wplayer_mark.png`（启动页）都不在包里，资源名还被混淆成 `0w.xml` 这类短名 → 运行时通知找不到小图标。
- 机制查证（`D:\dev\flutter\packages\flutter_tools\gradle\src\main\kotlin\FlutterPlugin.kt` / `FlutterPluginUtils.kt`）：新版 Flutter Gradle 插件在 `shouldShrinkResources(project)`（Gradle 属性 `shrink`，**默认 true**）为真时，对 release buildType 自动设置 `isMinifyEnabled = true` + `isShrinkResources = isBuiltAsApp(project)`，并附加 `proguard-android-optimize.txt` 与 flutter 自带 proguard 规则——即 **R8 混淆 + AGP 资源收缩是 Flutter 插件隐式打开的，项目 build.gradle.kts 里没有任何显式配置**。AGP 9 的资源收缩器把「只在 Dart 里按名字引用」的 res PNG（通知图标 `drawable/ic_stat_wplayer` 由 `AudioServiceConfig.androidNotificationIcon` 字符串引用、启动页 mark 由 launch_background 引用的 nodpi PNG）判为未引用资源丢弃，并对保留资源做名字混淆；Dart 侧混淆（`--obfuscate`）与 R8 无关，不受影响。

**修复（核心稳固性，不加新功能）**
- `android/gradle.properties` 新增 `shrink=false`（Flutter 插件官方开关，跳过插件注入的 minify/shrink 配置）；`android/app/build.gradle.kts` release buildType 再显式 `isMinifyEnabled = false; isShrinkResources = false` 双保险（插件在 plugins 块应用、先于 android{} 块求值，显式配置生效）。保留：release lint 关闭、`kotlin.incremental=false`、jvmargs、compileSdk 37、debug 签名，均未动。
- 通知小图标改矢量：新增 `res/drawable/ic_stat_wplayer.xml`（24dp 纯白单色 vector，viewport 24，`<group>` 把 `ic_launcher_monochrome.xml` 的 108dp 品牌几何逐字缩放 0.3827、平移 -8.666 居中——唱片 + evenOdd 挖空标环 + 音符 + 声波弧）；删除 `res/drawable-nodpi/ic_stat_wplayer.png`，`tool/render_brand_icons.py` 不再生成它（docstring 同步更新）。矢量 drawable 无「被资源收缩器丢弃」风险，即使未来重新打开收缩也稳。
- `player_service.dart`：新增公开 `mediaItemForTrack()`（可单测）——`MediaItem` 补齐 `artUri`（曲目 artworkKey 的 `content://`/`file://` 原样、绝对路径映射 `file://`，无封面回退品牌 mark 缓存文件）与 duration（<=0 置 null）；`_syncState` 补 `systemActions: {MediaAction.seek}`、`updatePosition`、`speed`、`queueIndex`（进度只在状态变化/seek 后同步，不高频刷新），通知卡片具备 play/pause/skip-next/skip-prev/seek 全套 action；`MediaSession` 元数据与 PlaybackState 由 audio_service 走默认通知构建，未覆写。无封面兜底 mark 的实现：audio_service 的 artUri 只支持 `content://`/`file://`/`http(s)`（Android 侧 BitmapFactory/openFileDescriptor），`android.resource://` 不被加载，所以 handler 启动时把 `assets/branding/wplayer_mark.png`（release 包内必然存在）拷到应用缓存目录，以 `file://` URI 兜底并在就绪后补发当前曲目。
- 启动页：资源收缩关闭后 `wplayer_mark.png` 稳定保留，实现与观感不变（深色底 + 居中彩色 mark）。

**测试**
- 新增 `test/notification_media_test.dart`（11 项）：`mediaItemForTrack` 元数据（title/artist/album/id/duration/extras/artUri 三种来源与回退、duration<=0 置 null）＋资源一致性防回归（ic_stat 矢量存在且为白色单色 24dp、service 引用同名、旧 nodpi PNG 已删、wplayer_mark 保留且被 launch_background 引用、mipmap 各密度 PNG 存在、源码含 seek/position 同步）。`flutter test` 共 **142 项**全部通过；`flutter analyze` 0 error / 0 warning（仅剩模板 info）。

**验证（MuMu，Android 15，adb 127.0.0.1:7555）**
- 重构 release（`tool/build_release.ps1`，split-per-abi + obfuscate）：`app-arm64-v8a-release.apk` **24.27 MB（25,450,837 B）**，SHA-256 `0269675e5b519f154be8021566b32286bf8a1f2d59200644e2767af987cd74ec`（关闭 R8 后比收缩版 21.5 MB 大约 2.8 MB，换来资源完整性）。
- APK 资源 dump（aapt2）：`res/` 102 项、PNG 57 张（旧 release 只有 6 张）；资源**表名保留原名**（`drawable/ic_stat_wplayer` 0x7f060012 → res/q1.xml 矢量、`drawable/wplayer_mark` nodpi PNG、`drawable/launch_background`、`mipmap/ic_launcher` mdpi~xxxhdpi + anydpi-v26 全密度、audio_service 的 pause/play_arrow/skip_next/skip_previous/fast_forward/rewind/stop 全套）。注：AGP 9 在 release 仍默认做**资源文件路径缩短**（res/9w.png 这类短文件名），与收缩无关、表内资源名不变，运行时按名字查找不受影响。
- 真机：`adb install -r` 后冷启动、点迷你播放条 ▶ 起播——**不再崩溃**（pid 存活，logcat 无 FATAL / Invalid notification）；`dumpsys media_session`：session `io.github.wadvcode.wplayer/media-session/14` active、`PlaybackState{state=PLAYING(3), speed=1.0, actions=3670015（含 SEEK_TO）, position 同步}`、metadata 有 title/artist/album/duration、队列 size=6；`dumpsys notification --noredact`：`icon=Icon(typ=RESOURCE id=0x7f060012)`（= ic_stat_wplayer 矢量）、`android.largeIcon` 位图、actions Pause/Previous/Next、category=transport、color #29B6F6。
- 通知栏截图 `docs/screenshots/media_card_notification.png`：Android 15 系统媒体卡片显示 标题「山丘 （Cover 李宗盛） - 金玟岐」、歌手、封面（无内嵌封面的曲目回退品牌 mark——唱片 + 亮青蓝唱片标 + 音符，即卡片中央放大的图形）、上一首/暂停/下一首与可拖动进度条；`docs/screenshots/now_playing_release.png` 为应用内正在播放页播放中状态（release 包）。
- `flutter analyze` 0 error / 0 warning（仅剩模板 info）；`flutter test` 共 **142 项**全部通过。

**遗留**
- 无封面曲目的兜底封面走「assets → 应用缓存目录拷贝（file://）」路径，首次起播前若缓存文件尚未就绪，系统媒体卡片会短暂显示系统默认占位图，随后刷新为 mark；已确认 release 下缓存文件正常生成（/data/data/io.github.wadvcode.wplayer/cache/wplayer_mark_notification.png）。
- release 仍默认资源文件路径缩短（AGP 9 行为），已验证不影响按名查找；若未来要彻底关闭可再查 `aapt2` 优化开关。
- 关闭 R8 后 Java 层不再压缩（包体 +~2.8 MB）；如需恢复 R8（minify-only、不开资源收缩），需为 audio_service/image_picker 等插件补 proguard keep 规则，本轮按「核心稳固优先」未做。

### 10. MediaSession 全形态补齐（媒体键 / 音频焦点 / 拔耳机暂停 / 状态一致性 / 队列元数据）

**背景与基线**
- 第 9 节后通知媒体卡片已可用（metadata + playbackState + 通知 action）。本轮对齐 `navigator.mediaSession` 的手机端形态：硬件/耳机/蓝牙媒体键、音频焦点、拔耳机自动暂停、暂停态一致性、队列元数据。目标配置（audio_service 0.18.19 + just_audio 0.10.6 + audio_session 0.2.4）。

**机制查证（pub-cache 源码）**
- 媒体键：`AndroidManifest.xml` 已有 `com.ryanheise.audioservice.MediaButtonReceiver`（MEDIA_BUTTON intent-filter）+ `AudioService`（MediaBrowserService）；audio_service 原生侧 `AudioService.java` 处理 `KEYCODE_MEDIA_PLAY_PAUSE` 等键码并路由到 handler 的 play/pause/skipToNext/skipToPrevious。无需新代码，验证即可。
- 音频焦点 + 拔耳机：audio_service 本身不做焦点/噪声处理，委托 audio_session；**just_audio 默认 `handleInterruptions=true`**（`lib/just_audio.dart` 370-416 行）：`becomingNoisyEventStream.listen(pause)`（ACTION_AUDIO_BECOMING_NOISY → 暂停）、`interruptionEventStream` 里 transient pause → `pause()+_playInterrupted=true`、焦点归还 → `_playInterrupted` 时自动 `play()`、permanent loss（unknown）→ 暂停不自动恢复；起播时 `handleAudioSessionActivation=true` 经 `audioSession.setActive(true)` 申请焦点。**PlayerService 不传这两个参数**（保持默认即全形态），已有源码一致性测试防回归。
- 状态映射：audio_service 原生 `AudioService.java` 把 `AudioProcessingState` 映射为 PlaybackState：`buffering→STATE_BUFFERING`、`ready/completed→STATE_PLAYING/STATE_PAUSED（按 playing）`、`idle→STATE_NONE`，且 **ready→idle 转换会触发原生 `stop()`（撤通知/停服务）**。

**修复（关键缺陷）：暂停态映射错误**
- 旧 `_syncState` 写死 `processingState: _playing ? ready : idle` —— 暂停时落回 idle，原生侧映射为 STATE_NONE 并触发 `stop()`：暂停即拆通知卡片、PlaybackState 变 NONE（不符合「暂停时卡片保留且按钮变播放」的 MediaSession 形态）。
- `player_service.dart`：handler 新增 `processingStateStream` 订阅与 `_processing` 字段，`_syncState` 改用真实处理状态（暂停保持 ready → STATE_PAUSED、缓冲 → STATE_BUFFERING、播完 → completed）；新增公开纯函数 `audioProcessingStateFor(ProcessingState)`（可单测的映射）；speed 仅在 `playing && ready` 时 1.0（暂停/缓冲时进度静止）；`stop()` 同步取消新订阅。
- 队列/模式同步时序：`playQueue()` 改为**起播前**先 `_syncHandlerQueue()`（通知栏元数据在起播瞬间就绪，不会短暂显示旧曲目）；`restoreLastSession()` 恢复队列后也同步一次（冷启动后未点播放前通知元数据就绪）；新增 `syncPlayMode(loopMode, shuffle)` + 纯函数 `repeatModeFor(LoopMode)`，`setPlayMode` 时把循环/随机模式写入 MediaSession（蓝牙设备/系统控件可显示，AVRCP 形态）。
- `player_provider.dart`：`_syncHandlerPlayMode` 辅助；`playQueue`/`restoreLastSession`/`setPlayMode` 接入上述同步。

**测试**
- 新增 `test/media_session_state_test.dart`（12 项）：映射函数（processing/repeat 全分支）；handler 行为（FakePlayerService 驱动流）——暂停保持 ready（STATE_PAUSED）且 controls 切换为 play、speed=0（**音频焦点被抢/拔耳机的回调路径即 playingStream→false**，同一条通路单测覆盖）；焦点归还自动恢复 playing/speed=1；buffering/completed 形态；syncMediaQueue 的队列/queueIndex/mediaItem 跟随 currentIndex 更新且非法索引忽略；syncPlayMode 三档循环+随机；seek 转发；通知栏/媒体键控制通路（handler.play/pause/skipToNext/skipToPrevious → PlayerService 调用计数）；源码一致性（未禁用 `handleInterruptions`/`handleAudioSessionActivation`、processingStateStream 驱动）。`FakePlayerService` 补 next/previous 调用计数。`flutter test` 共 **155 项**全部通过；`flutter analyze` 0 error / 0 warning（仅剩模板 info）。

**验证（MuMu，Android 15，adb 127.0.0.1:7555；release app-arm64-v8a-release.apk）**
- 包：`tool/build_release.ps1` split-per-abi + obfuscate，`app-arm64-v8a-release.apk` **24.27 MB（25,450,837 B）**，SHA-256 `342e7eb1dd97493fa74f68461d37d4ceaf3b610c8e9b7a0961c91fe99051401a`（与第 9 节同尺寸，改动纯 Dart 层）。安装后全程无 FATAL / Invalid notification（logcat）。
- **锁屏卡片**：MuMu 默认无 keyguard，临时 `locksettings set-pin 1234`（验证后已 clear 恢复）→ 熄屏唤醒，`mDreamingLockscreen=true`，锁屏媒体卡片显示 标题「风吹麦浪 - 李健」、品牌 mark 封面、暂停/上一首/下一首与进度条（截图 `docs/screenshots/lockscreen_media.png`）；锁屏下 `input keyevent 127` 切换播放/暂停生效（PAUSED(2) 位置保留）。
- **媒体键**：`adb shell media dispatch` 在该 MuMu 镜像不存在（shell 无 media 命令），改用等价的 `input keyevent`：126（PLAY）起播 `PLAYING(3) speed=1.0`；127（PLAY_PAUSE）播放↔暂停往返正确（暂停位置保留、再按恢复）；88（PREVIOUS）切上一首（metadata 从 风吹麦浪→若把你，active item id 5→4，position 复位）；87（NEXT）切下一首（4→5）；当前在队尾（active item id=5=size-1）时 NEXT 正确 no-op（hasNext=false）。MediaButtonReceiver 路由（dumpsys media_session 的 mediaButtonReceiver=MBR{...MediaButtonReceiver}）确认。
- **音频焦点**：起播中用第二个播放源抢占——`am start -a android.intent.action.VIEW` 一个 mp3 交给系统播放器播放后，wPlayer 的 session 自动 `PLAYING(3)→PAUSED(2)`（位置 10137 保留、speed=0.0，状态一致不拆卡）；系统播放器停止后手动 keyevent 126 恢复（位置 10157 续播）。对应「permanent loss 暂停、用户手动继续恢复」的正确形态；transient loss 暂停→归还自动恢复由单测覆盖（just_audio interruptionEventStream 通路）。
- **becoming noisy（拔耳机）**：Android 15 的 `cmd audio` 无设备连接状态注入命令，`am broadcast -a android.media.AUDIO_BECOMING_NOISY` 为受保护广播（shell uid 2000 发送被 SecurityException 拒绝），模拟器上无法真实拔出耳机——由 just_audio 默认处理（becomingNoisyEventStream→pause，pub-cache 源码 372-375 行确认）+ 源码一致性单测防关闭；暂停后 MediaSession 同步通路已有单测与真机验证。
- **状态一致性（dumpsys media_session）**：播放中 `state=PLAYING(3), speed=1.0, actions=3670015（含 SEEK_TO）, active item id=queueIndex`；暂停后 `state=PAUSED(2), speed=0.0, position 保留`；`dumpsys notification --noredact` 暂停时 actions=[0] "Play"、[1] "Previous"、[2] "Next"（按钮随状态翻转），category=transport、flags=NO_CLEAR、小图标 0x7f060012（ic_stat_wplayer 矢量）、largeIcon 位图；session active=true、controllers=7。恢复冷启动后未播放时 session 即存在且 `state=PAUSED(2)`（不再是 STATE_NONE/被 stop）。
- **队列元数据**：`dumpsys media_session` 显示 `queue size=6`，active item id 与当前索引一致；queueTitle 未设置（audio_service 默认 null，系统按队列列表展示）。

**改动文件**
- `lib/services/audio/player_service.dart`（processingState 订阅与映射、_syncState 修复、syncPlayMode/repeatModeFor/audioProcessingStateFor、stop 清理）
- `lib/state/player_provider.dart`（playQueue/restoreLastSession 时序、setPlayMode 同步、_syncHandlerPlayMode）
- `test/media_session_state_test.dart`（新增 12 项）、`test/support/fake_player_service.dart`（next/previous 计数）
- `docs/analysis/design.md`（本节）、`docs/screenshots/`（界面截图）

**遗留**
- 拔耳机自动暂停无法在 MuMu 上真实触发（受保护广播 + 无音频设备注入命令），覆盖方式为 pub-cache 源码确认（just_audio 默认通路）+ 源码一致性防回归单测 + 暂停同步通路真机验证；真机插拔耳机可按「拔出后自动暂停、通知卡片变播放键」复核。
- MediaSession 的 repeat/shuffle 模式已写入 playbackState（单测覆盖），但 Android 15 `dumpsys media_session` 不输出这两个字段，蓝牙设备上的实际显示未真机验证（无车载/蓝牙外设）。
- `media dispatch` 在该 MuMu 镜像缺失，媒体键验证采用 `input keyevent` 等价键码；与耳机线控/蓝牙 AVRCP 同一 MEDIA_BUTTON 通路（同一 MediaButtonReceiver/session 路由）。

### 11. 完整元信息读取与全链路展示（完整标签维度）

**背景与依据**
- 元信息与展示维度：专辑、专辑歌手、封面、流派、年份、作曲、曲目号/总数、碟号、比特率/采样率、内嵌歌词、备注；旧版 wPlayer 只读标题/歌手/专辑/曲目号/时长，且本地文件扫描 `artworkKey` 恒为空、封面只覆盖 MediaStore 的 `content://` 路径，列表副标题只显示歌手。
- 本轮保持最小权限路线（仍只有 `READ_MEDIA_AUDIO` / `READ_EXTERNAL_STORAGE`），不引入标签编辑与复杂导入导出。

**数据模型与数据库迁移**
- `lib/domain/models/track.dart` 新增字段（全部带默认值，兼容旧构造与测试）：`trackTotal`、`albumArtist`、`genre`、`year`、`discNumber`、`composer`、`bitrate`（bps）、`sampleRate`（Hz）、`lyrics`、`comment`；新增 `hasLyrics`、`effectiveAlbumArtist`、`extension`（兼容 SAF 百分号编码 URI）、`subtitle`（`歌手 · 专辑`，未知专辑只显示歌手）、`sampleRateLabel`（44.1 kHz / 48 kHz）、`bitrateLabel`（320 kbps）、`qualitySummary`（`FLAC · 900 kbps · 44.1 kHz`）与 `copyWith(id:)`。
- `lib/data/db/app_database.dart`：drift `schemaVersion` 2 → 3，`onUpgrade` 用 `m.addColumn` 为 10 个新列原地迁移（不重建表，保留 id、我的歌单、最近播放与队列快照引用）；`app_database.g.dart` 已用 build_runner 重新生成。
- `lib/data/repositories/library_repository.dart`：`upsertTracks` 由「按 path 删后插」改为「按 path 原地 UPDATE，0 行受影响再 INSERT」，修复重复扫描导致曲目 id 变化、我的歌单 / `recent_plays` / `player_state` 队列引用全部失效的缺陷；同一批次重复 path 以后者覆盖。`tracksByArtist` 同时匹配曲目歌手与专辑歌手；曲目排序统一加入 `discNumber`。

**元信息读取链**
- 本地文件（`audio_file_scanner.dart`）：`readAudioFileMetadata` 用 `audio_metadata_reader` 读 `albumArtist / genres / year / trackTotal / discNumber / bitrate / sampleRate / lyrics / pictures`；另用 `readAllMetadata` 的原始标签模型补齐 `AudioMetadata` 未暴露的字段：MP3 的 `composer`(TCOM)、`bandOrOrchestra`(TPE2 → 专辑歌手)、`leadPerformer`(TPE1 → 曲目歌手，纠正库内 MP3 字段优先级)，Vorbis/APE 的列表型 `composer/comment/albumArtist`（注：库内 ID3v2 解析器不解析 COMM 帧，MP3 备注仅能取到 ID3v1 的 comment，`comments` 提取逻辑保留待库升级）。首张内嵌封面（优先 `coverFront`）由 `saveArtworkFile` 按稳定 FNV-1a 哈希命名写入应用缓存 `artwork/` 目录，路径作为 `artworkKey` 入库；解析失败仍回退文件名/未知占位。
- `scan_types.dart` / `library_scanner.dart`：`MediaSong`、`ScannedAudioEntry` 扩展 10 个标签字段；`rowsFromSongs` / `rowsFromFolderPick` / `mergeTracks` / `rowsFromLocalPaths` 全量映射；SAF/缺少 MediaStore albumId 的来源用 `stableAlbumId(专辑名, 专辑歌手)` 生成稳定专辑 ID（未知专辑为 0），同一专辑内按 `discNumber → trackNumber → title` 排序；`decodeTrackNumbers` 兼容 `3/12`、MediaStore `trackNumber*1000+total` 编码与缺省。
- Android 原生（`MainActivity.kt`）：
  - `querySongs` 投影按系统版本渐进补充：`YEAR`（全部）、`ALBUM_ARTIST / GENRE / COMPOSER / DISC_NUMBER / BITRATE`（API 30+）、`SAMPLERATE`（API 36+），其余用 `getColumnIndex` 容错读取，不提升 minSdk（仍 24）。
  - `readAudioEntry`（SAF / 文档）用 `MediaMetadataRetriever` 补读 albumArtist/genre/year/discNumber/composer(writer 回退)/bitrate/sampleRate/trackTotal，并把 `embeddedPicture` 写入 `cacheDir/artwork/<path hash>.<ext>` 作为 `artworkUri`。
  - `media_store` 通道新增 `readArtwork(uri)`：工作线程用 `ContentResolver.openInputStream` 读取 `content://` 封面或本地文件字节，返回 `ByteArray?`。
- 封面解析（`artwork_image_provider.dart` + `resolveTrackArtwork`）：`content://` 走新的 `ArtworkImageProvider`（通过 `readArtwork` 取字节后交引擎解码，复用 Flutter ImageCache；测试环境返回 null 避免平台通道）；`file://`、绝对路径、Windows 路径走 `FileImage`；`mini_player._Cover` 不再只支持 `Image.file`，统一改用 `resolveTrackArtwork`。`AlbumCover` / `CoverArtwork` / `TrackTile` / 我的歌单详情 / 歌曲信息弹窗均复用该解析。

**聚合、展示与功能补齐**
- `library_provider.dart`：`AlbumGroup` 增加 `albumArtist / year / genre / quality`（专辑歌手优先取标签，统一专辑歌手时不显示「多位艺人」；年份取首个非零值；流派去重合并；音质取首个曲目摘要）；`ArtistGroup` 增加 `artworkKey`（组内首张有封面的曲目）作为头像。
- 首页（`home_page.dart`）：曲目行副标题改为 `歌手 · 专辑`（`TrackTile` / 歌曲信息弹窗）；专辑网格追加年份 `歌手 · N 首 · 年份`；歌手列表与歌手详情页使用封面头像；专辑/歌手筛选计数同步扩展；搜索框提示更新；子视图切换行新增排序菜单（默认 / 按标题 / 按歌手 / 按专辑 / 按年份 / 按格式，歌曲与专辑视图生效，筛选激活时显示「清除筛选」）；每首歌末尾新增「歌曲信息」按钮。
- 歌曲信息弹窗（`ui/widgets/track_info_sheet.dart`）：封面 + 标题/歌手/专辑·年份 + 专辑 / 专辑歌手 / 歌手 / 流派 / 年份 / 曲目（含总数）/ 碟号 / 作曲 / 时长 / 音质 / 内嵌歌词有无与行数 / 备注 / 文件路径。
- 专辑详情页（`album_detail_page.dart`）：在歌手/曲目数/时长基础上展示专辑歌手（与展示歌手不同时）、年份、流派、音质摘要；曲目行带封面。正在播放页（`now_playing_page.dart`）：标题下新增 `专辑 · 年份 · 流派` 摘要与音质摘要，AppBar 新增歌曲信息入口。我的歌单详情页与最近播放复用带封面的 `TrackTile`/`CoverArtwork` 与 `歌手 · 专辑` 副标题。
- 歌词（`lyrics_provider.dart`）：把入库的 `track.lyrics` 作为 `embeddedLyrics` 传给 `LyricsLoader`，SAF `content://` 曲目与已扫描曲目无需再次读文件即可显示内嵌歌词（仍保持 `.lrc` 文件优先）。
- 通知/系统媒体卡片（`player_service.dart`）：`mediaItemForTrack` 补充 `genre`，其余 `MediaItem` 字段（title/artist/album/artUri/duration/extras）保持既有断言兼容。
- 搜索与筛选（`search_provider.dart`）：`applyLibraryFilter` 匹配标题/歌手/专辑/专辑歌手/流派/年份/作曲/路径，扩展名优先用 `Track.extension`；新增 `LibrarySortMode`（`defaultOrder / title / artist / album / year / format`）与 `sortTracks`（年份新→旧、未知最后；默认顺序原样返回）、`librarySortProvider`，`filteredLibraryProvider` 先筛选再排序。

**测试与验证**
- 新增 `test/metadata_test.dart`（26 项）：Track getter/格式化、`decodeTrackNumbers`、`stableAlbumId`、`saveArtworkFile`（PNG/JPEG/WebP 命名）、手工构造 ID3v2.3 MP3 样本验证 `readAudioFileMetadata` 完整标签与内嵌封面缓存落盘、`rowsFromSongs/rowsFromFolderPick/rowsFromLocalPaths` 字段映射与回退、`ScannedAudioEntry.fromMap`、损坏文件回退、新字段入库读出、重复扫描保留 id（我的歌单 / 最近播放 / 队列快照 / 按 id 批量取仍有效）、同批次重复路径后者覆盖、`tracksByArtist` 与碟号排序、筛选/排序、专辑/歌手分组的专辑歌手/年份/流派/音质/封面聚合、`filteredLibraryProvider` 排序，以及 3 项 widget 测试（曲目行副标题、歌曲信息弹窗完整标签、专辑网格/详情展示年份/流派/音质、按流派/年份/专辑歌手搜索）。
- `flutter test`：**181 项全部通过**（原 155 项断言保持通过，仅 `notification_media_test` 的 extras 保持不变）；`flutter analyze`：0 error / 0 warning（仅剩模板 `material.dart` 弃用与 `onReorder` 弃用 info）。
- `flutter build apk --debug` 验证 Android/Kotlin 编译通过。

**未真机验证 / 遗留**
- `readArtwork` 经 `ArtworkImageProvider` 读取 MediaStore `content://` 封面的真机表现、API 30+/36+ 的 MediaStore 扩展列（不同厂商 MediaProvider 可能返回空值或缺失列）、`MediaMetadataRetriever` 读取各扩展标签与内嵌封面缓存、以及 `content://` 曲目在通知栏/锁屏的封面加载仍需真机抽查；桌面/测试环境已覆盖降级路径（解析失败回退占位图）。
- `audio_metadata_reader` 对 MP4/M4A 不解析 `aART`（专辑歌手）与作曲字段，此类文件目前依赖 MediaStore / MediaMetadataRetriever 通道补齐；内嵌歌词仅对库支持格式生效。
- 未引入标签编辑写回、每曲 EQ 绑定、桌面快捷方式、设为铃声、复杂筛选器（按流派/年份独立筛选器）与整库导入导出。

### 12. 深色紧凑风格首页 / Dock / 正在播放转场与下滑收起 / 多选批量与扩展功能 / B 档均衡器

**UI 总览（深色为主视觉，保留 深色 / 浅色 / 跟随系统 与强调色预设，默认深色 + 青蓝）**
- 首页 4 个 Tab：`曲库`、`我的歌单`、`最近播放`、`设置`。曲库顶部标签仅 `歌曲 / 专辑 / 歌手`（PageView 可左右滑动无缝切换并记住上次选中标签 `ui.librarySection`，标签右侧定位按钮按当前子标签滚动到正在播放的歌曲 / 专辑 / 歌手），顶部栏仅 `标题 + 搜索图标 + 排序 + 更多(⋮)`（点击搜索展开搜索栏；「更多」只保留曲库操作：添加文件夹（推荐）/ 添加文件 / 扫描本地音乐）；专辑为双列大封面网格，歌手为圆形头像列表，当前播放的专辑 / 歌手项带跳动标记。
- 我的歌单 Tab：顶部「我的歌单」+ 新建与排序/更多；3 列九宫格卡片（自适应拼贴封面，前 4 首有封面曲目，无则品牌占位）+ `我的歌单名` + `N 首 · 总时长`；点击进入现有我的歌单详情页；卡片菜单/长按支持 播放全部 / 重命名 / 删除；空态为品牌图标 + 说明 + 大按钮「新建我的歌单」；不做智能我的歌单。
- 设置 Tab：`SettingsPage(embedded: true)` 嵌入无返回箭头，分组卡片依次为 外观（主题、强调色）→ 音频（均衡器入口）→ 曲库与文件夹（已授权文件夹、扫描）→ 搜索历史 → 关于。
- Dock（`ui/widgets/mini_player.dart` 的 `AppDock` / `MiniPlayer`）：悬浮圆角、左右 10dp、贴底安全区、不透明深色表面 + 轻阴影，随封面主色微微着色（无封面为中性表面 `artwork_tint.dart`）。迷你条含小封面、标题/副标题、播放暂停、下一首，底部细进度线位于歌曲信息行与底部导航栏之间；整条点击进入正在播放页，左右滑动切歌；底部导航只显示 4 个大图标（曲库/我的歌单/最近播放/设置，不显示中文标签；用 Tooltip/Semantics 保留无障碍与测试定位），未播放时只显示导航。滚动隐藏/滑回（`home_page.dart` `_onScrollNotification` / `_setDockHidden` / `_scheduleDockShow`）：向下滚动滑出，向上滚动、回顶、滚到底或停止滚动约 1s 后以 200ms 动画滑回；内容不足一屏始终显示；多选或弹窗时保持显示。
- 正在播放页重做（大封面默认风格）：居中大方形圆角封面（16dp 圆角 + 阴影，`CoverArtwork` 复用统一封面解析）；有封面时背景为专辑封面高斯模糊铺满并压暗、无封面回退强调色渐变光晕；标题 + 喜欢红心、歌手 + 睡眠定时；进度条（左当前/右总时长）；五键控制排 = 左「播放模式」单按钮循环切换 + 上一首 + 播放/暂停 + 下一首 + 右「播放队列」按钮；顶栏 `收起` + 正在播放 + `歌曲信息 / 歌词 / 均衡器`；保留歌词视图与可重排队列视图（队列视图通过返回键回到封面）。**已移除旧黑胶旋转转盘（`_SpinningDisc` / `AnimatedRotation`）。**
- 播放链路（`state/player_provider.dart`、`services/audio/player_service.dart`）：`playing / processingState / position / duration / index` 全部由 just_audio 流驱动，作为**单一事实来源**（`PlayerNotifier` 内部 `_playing`/`_processing` 镜像，UI 只读不推算）。`toggle()` 依据真实状态切换，`ProcessingState.completed` 时先 `seek(0)` 再 `play`（`play()` 同样处理，解决“播完按钮点播放无效”）；`playQueue`/`_replaceQueue` 的 `play()` 改为 `unawaited`（just_audio 的 `play()` Future 挂起到暂停，绝不能 await）。
- 进度/动画复位修复：`currentIndexStream` 只在**当前曲目真的变了（按 id+path 判定）**时清零位置并记录最近播放；同一曲目的重复 index 事件（切随机/循环时 just_audio 重排队列会再次抛出）直接忽略 → 解决“切模式进度/转盘重置一下又回到原位”。
- 播放模式：`PlayMode` 用四个不同字符串 `order / loopAll / loopOne / shuffle` 表示与持久化（写入 `player_state.loop_mode`，`PlayMode.parse` 仅接受枚举名）；正在播放页左侧单按钮 `PlayModeButton` 循环切换 顺序播放 → 列表循环 → 单曲循环 → 随机播放，切换不重建队列、不动进度、不打断播放。
- 转场（`ui/widgets/now_playing_route.dart`）：已回归**标准整页跳转** `nowPlayingRoute()` → `NowPlayingRoute`（`MaterialPageRoute` 子类，平台默认转场 + 封面 Hero 共享），去掉了之前的自定义淡入/上滑/缩放/遮罩动画；仅保留 `setInteractiveOpaque` 供下滑手势期间临时透出下层页面。
- 下滑收起（`now_playing_page.dart`）：页面跟随手指下移、背景渐隐；超过 110dp 或速度 > 750 收起，否则弹回；`_restoreOpaqueTimer` 230ms 后恢复不透明；不影响返回键与收起按钮。

**多选、批量操作与删除 / 分享（`state/batch_provider.dart`、`state/track_actions.dart`、`state/file_actions_provider.dart`、`ui/widgets/track_selection.dart`、`track_actions_ui.dart`、`selection_host.dart`、`track_tile.dart`、`album_tile.dart`）**
- 长按任意曲目（轻触感反馈）进入选择模式并选中该曲；已选行显示圆形勾选并高亮；选择模式单击切换勾选不播放；支持滚动选择与区间选择（`SelectionNotifier.rangeToggle`：长按另一项将首个已选项到该项之间全部勾选或取消）；顶部选择栏 `关闭 + 已选 N 首 + 全选/取消全选`；Dock 滑出并在同位置滑入 `BatchActionBar`；返回键 / 关闭 / 切换 Tab / 切换分类退出选择。
- 批量操作栏顺序：`下一首播放`、`加入队列`、`加入我的歌单`、`分享`、`删除`、`更多`。
  - `加入我的歌单`：多选我的歌单弹窗（复选框、全选、新建我的歌单），已存在曲目自动跳过并提示数量（`BatchNotifier.addToPlaylists`）。
  - `分享`：系统分享面板（原生 FileProvider，本地文件 / 可授权 `content://` 直接分享音频），不可分享时回退 `标题 - 歌手` 文本（`shareFallbackText`）。
  - `更多`：`播放选中`、`喜欢/取消喜欢`、`评分`、`书签`；仅单曲额外提供 `歌曲信息`、`歌词`（有歌词时）、`跳到专辑`、`跳到歌手`。
  - 非选择模式非当前曲目行尾显示 `时长 + ⋮`（`TrackMenuButton`，40×40 / 图标 24），正在播放曲目行尾替换为三条竖线跳动动画标记（`PlayingBarsIndicator`，无 `歌曲菜单`），菜单涵盖 播放、下一首播放、加入队列、加入我的歌单、喜欢、评分、书签、分享、歌曲信息、歌词、跳到专辑、跳到歌手、从我的歌单移除（我的歌单详情）、删除；列表中点击正在播放曲目只打开播放页、不重新起播并保持进度（`playOrOpenNowPlaying` 按 id+path 判定），点击其他曲目正常播放。
- 覆盖范围：曲库歌曲（含搜索结果）、专辑详情、歌手详情、我的歌单详情（`SelectionHost` 包装，额外「从我的歌单移除」）、最近播放；专辑/歌手网格暂不支持。
- 删除：二次确认文案明确「删除手机音频文件后不可恢复」；本地文件直接删除，SAF 用 `DocumentsContract.deleteDocument`，MediaStore 用 `ContentResolver.delete`（`MainActivity.kt` 新增文件删除/分享通道 + `AndroidManifest.xml` FileProvider + `res/xml/file_paths.xml`）；无权限或失败提供「仅从曲库移除」/「保留在曲库」；同步从曲库、我的歌单、最近播放、保存队列移除（`LibraryRepository.deleteTracks`、`PlayerNotifier.removeTracks`），正在播放曲目被删则跳下一首或停止。
- 扩展功能（本地库持久化，`Tracks` 表 v4 新增 `liked / rating / bookmarkMs`，`Track.copyWith` 支持）：喜欢红心、5 星评分（可清除）、书签（保存/续播/清除播放进度，`PlayerNotifier.playQueue(startPosition:)`）。不做标签写回、每曲 EQ、桌面快捷方式、铃声。

**均衡器 B 档（零新依赖、不改播放链路；`state/equalizer_provider.dart`、`services/equalizer/equalizer_channel.dart`、`ui/pages/equalizer_page.dart`、`MainActivity.kt`）**
- 基于系统 `AudioFx`：展示设备全部频段（通常 5 段），总开关，8 个内置预设 + 自定义预设保存/套用/删除；`BassBoost` 低音增强开关与强度；`PresetReverb` 混响开关与预设（关闭/小房间/中房间/大房间/中厅/大厅/板式）。设备不可用或 `bandCount<=0` 时回退展示 3 段默认频段并禁用交互、显示说明。
- 原生：`BassBoost.strength` getter 不可用，改为 Dart 通道在 Kotlin 侧记录 `bassStrengthValue`；`onDestroy` 释放 Equalizer / BassBoost / PresetReverb。
- 修复：自定义预设保存弹窗改用独立 StatefulWidget 持有 `TextEditingController`，避免关闭动画期间 controller 已释放；`EqualizerState.copyWith` 增加 `clearCustomPreset`，`_safeLoad` 捕获加载异常。

**测试与验证（本轮收尾）**
- 新增测试文件：`test/track_actions_test.dart`（19 项，数据/状态/服务层：区间选择、分享回退文本、原生通道降级、喜欢/评分/书签持久化与夹紧、删除级联清理我的歌单/最近/队列快照、`PlayerNotifier.removeTracks` 6 场景、`PlaylistSummary` 派生、最近播放删除同步）；`test/track_extras_ui_test.dart`（23 项，多选/批量栏/菜单/加入我的歌单/分享/更多/红心/评分/书签/歌曲信息/歌词/跳转/真删除与仅曲库移除/详情页多选/最近播放多选）；`test/home_shell_ui_test.dart`（6 项，Dock 滚动隐藏与 1s 滑回、内容不足一屏、迷你条控制与滑动切歌、我的歌单卡片拼贴与菜单、设置 Tab 嵌入与分组顺序）；`test/now_playing_ui_test.dart`（2 项，转场时长 340/280ms、Hero 共享、控制与喜欢、下滑阈值弹回/收起与返回键）；`test/equalizer_ui_test.dart`（3 项，5 段频段与内置/自定义预设、BassBoost 与 PresetReverb、频段不可用回退）。
- 旧测试 `test/ui_features_test.dart`、`test/features_ui_test.dart`、`test/add_songs_ui_test.dart` 等同步适配新首页/新均衡器/新行尾；`flutter test` 共 **248 项**全部通过；`flutter analyze` 0 error / 0 warning（仅剩既有 `material.dart` 与 `onReorder` 弃用 info）。
- `flutter build apk --debug` 成功（`Built build\app\outputs\flutter-apk\app-debug.apk`）。
- 未真机验证：真机文件删除（本地/SAF/MediaStore 各权限分支）、系统分享面板与 `content://` 授权、AudioFx BassBoost/PresetReverb 在不同机型上的实际效果、Hero/下滑手势观感。

### 13. 全局紧凑化（深色紧凑风格大图标 Dock）

- 全局主题（`core/theme/app_theme.dart`）：`AppBar` 工具栏高 46、标题 19、左右图标 22；卡片圆角 12/14；`ListTileTheme` 统一 `dense: true` + `VisualDensity.compact`、标题 14 / 副标题 11.5；`IconButtonTheme` 统一 `VisualDensity.compact` + `shrinkWrap`；`Slider` 轨道 3、滑块半径 6、遮罩 12；`Chip` 紧凑内边距、字号 12；`SnackBar` / 输入框 / 按钮（Filled 高 36、Outlined 高 36、Text 高 32）/ 弹窗（圆角 18、标题 17）同步收紧；底部 Dock 圆角 20、左右 10dp、导航栏高 46、图标 26（无文字标签）；迷你条高 50、封面 36、标题 13 / 副标题 10.5、播放/下一首 25/23，进度线（2dp）位于歌曲行与导航之间。
- 首页（`ui/pages/home_page.dart`）：顶部栏高 44（选择栏 / 搜索栏 / 普通标题栏）、标题 20、子标签栏高 34（字号 13.5；三标签 PageView 滑动切换并持久化 `ui.librarySection`，右侧定位按钮 tooltip `定位到正在播放`）、类型筛选条高 28（自绘极紧凑胶囊 `_FormatChip`：高约 20、字号 10.5、内边距 8×3、圆角 8，替代 Material ChoiceChip）、搜索历史条高 30；曲库 / 最近 / 我的歌单详情 / 专辑与歌手详情统一 `TrackListView` 行高 `kTrackRowHeight = 65`；专辑网格间距 12/10、比例 0.8、标题 13.5 / 副标题 11；歌手列表行高 54、头像 40；我的歌单 Tab 为 3 列九宫格（`crossAxisCount: 3`、间距 10/8、`childAspectRatio: 0.68`、`maxWidth: 560`）自适应拼贴卡片；空态品牌图 68、按钮高 44/40；Dock 预留 `_kDockReserve = 122`。
- 曲目行（`ui/widgets/track_tile.dart`、`album_tile.dart`、`track_selection.dart`）：`TrackTile.height = kTrackRowHeight = 65`、封面 48（圆角 9）、左 12 右 4、标题 17 / 副标题 13.5、喜欢心 13、评分星 10；`TrackListView.rowExtent = 65` 与 `TrackTile.height` 保持同步，统一支撑 `queue / queueIndexFor / controller / padding / footer / sliver / onRemoveFromPlaylist / showAlbum`；详情页专辑横条高 106、封面 68、宽 78。
- Dock / 批量栏 / 弹窗（`ui/widgets/mini_player.dart`、`track_actions_ui.dart`、`common_dialogs.dart`、`track_info_sheet.dart`）：`TrackMenuButton` 40×40、图标 24、时长 11.5（当前曲目行尾替换为 `PlayingBarsIndicator` 跳动标记）；菜单项 `ListTile` 图标 20、标题 13.5 / 副标题 11，歌曲信息头封面 36；`BatchActionBar` 高 48、圆角 18、图标 19、标签 9.5；底部弹层圆角 18、把手更小、标题 15；`TrackInfoSheet` 封面 68、行距更紧。
- 设置 / 均衡器 / 详情页 / 正在播放页：设置分组标题 11.5、卡片圆角 14、横向 10、内边距 10；均衡器卡片圆角 14、频段滑块更紧凑、不可用空态品牌图 58；专辑/歌手详情封面 92/80、标题 17、底部留白 16；正在播放页顶栏高 40、图标 20、标题 18、封面最大 280×300、控制键 56/64、歌词行高 42、队列行高 65；左侧单 `PlayModeButton` 循环切换模式，下方右侧 `播放队列` 入场。
- 测试适配：Dock Tab 改用 `find.byTooltip('曲库' / '我的歌单' / '最近播放' / '设置')` 定位；`home_shell_ui_test.dart` 的 Dock 滚动隐藏测试改用与紧凑行高/预留匹配的滚动距离（-120 / +60），其余测试同步适配统一行高与当前曲目跳动标记。全量 `flutter test` **248 项**全部通过，`flutter analyze` 0 error / 0 warning。

### 14. 后续视觉调整与交互（首页放大 / 播放页点击封面进歌词 / 打包菜单）

- **迷你播放条**（`ui/widgets/mini_player.dart`）：歌曲行高 50 → **56**；右侧播放/下一首按钮 36×36 → **46×46**，图标 25/23 → **32/29**，两按钮间距 10dp、右侧留 6dp；底部 Dock 4 个导航图标 26 → **31**（+20%）。
- **首页歌曲列表与统一列表**（`home_page.dart`、`track_tile.dart`、`album_tile.dart`）：首页歌曲（`_SongsList`）、最近播放、专辑/歌手详情、我的歌单详情统一使用 `TrackListView`，`TrackListView.rowExtent = TrackTile.height = kTrackRowHeight = 65`；`TrackTile` 封面 48（圆角 9）、左 12 右 4、标题 17 / 副标题 13.5；行尾 `TrackMenuButton` 40×40 / 图标 24。其他非曲目列表（类型胶囊、搜索历史等）不变。
- **首页类型筛选胶囊放大 ~30%**（`home_page.dart` `_FormatChipsRow` / `_FormatChip`）：条高 28 → **37**、字号 10.5 → **13.5**、内边距 8×3 → **10.5×4**、圆角 8 → **10**、胶囊间距 5 → 6。
- **播放页歌词文字 +4px**（`now_playing_page.dart` `_LyricsView`）：当前行 15.5 → **19.5**、其他行 13.5 → **17.5**，行高 42 → **56**（自动滚动常量同步）。
- **底部 Dock「我的歌单」图标**：`playlist_play_rounded` → **`queue_music_outlined` / `queue_music_rounded`**（未选中/选中）。
- **播放页点击封面进歌词、返回回封面**（`now_playing_page.dart`）：封面外包 `_CoverTapArea`（用原始 `Listener` 判定轻点，不注册手势识别器，避免与下滑收起手势竞争导致首段位移被 slop 吞掉）；点击封面 `_showLyrics = true` 进入歌词视图；顶栏返回键 `_onBack` 与系统返回（`PopScope`）在歌词/队列子视图打开时只关闭子视图回到封面主视图，只有主视图下才退出播放页。
- **打包脚本**：根目录 `build_apk.cmd`（纯 ASCII 启动器）→ `tool/build_menu.ps1`（UTF-8 BOM，PowerShell 菜单）：`1` 完整包（`build_release.ps1` 默认 split-per-abi 三架构）、`2` 普通包（`-SingleArm64` 仅 arm64 单包 `app-release.apk`）、`0` 退出；自动设置 `JAVA_HOME` 与 Flutter PATH，完成后列出 `build\app\outputs\flutter-apk\` 产物。

### 15. 交互细化（统一列表、三标签滑动定位、我的歌单九宫格、播放模式单键、旧参考清理）

- 统一歌曲列表：`TrackListView` 作为曲库 / 最近播放 / 专辑详情 / 歌手详情 / 我的歌单详情唯一列表组件（`rowExtent = 65`），修复歌单详情行间距与首页不一致；`TrackTile` 行高 65、左右 padding 12 / 4、标题 17 / 副标题 13.5；行尾更多按钮加大为 40×40 / 图标 24。
- 曲库三标签：`歌曲 / 专辑 / 歌手` 改用 `PageView` + 保活页左右滑动无缝切换，记住上次标签并持久化 `ui.librarySection`；横向滑动不触发 Dock 隐藏。
- 定位按钮：标签栏右侧 `定位到正在播放` 按当前子标签定位到正在播放的歌曲 / 专辑 / 歌手（歌曲分页同步加载到底；分页后 Sliver 可能跳过布局，定位时先滚到当前末尾触发重排再滚到目标）；当前专辑封面右上 / 当前歌手行尾显示 `PlayingBarsIndicator`。
- 我的歌单：Tab 改为 3 列九宫格直接渲染（去掉底部卡片背景与边框，保留拼贴封面、名称、数量时长、菜单与点击进入详情）；歌单详情「添加到我的歌单」底部抽屉新增搜索（标题 / 歌手 / 专辑）、扩展名筛选、结果计数、全选当前 / 取消全选与空态。
- 播放模式与正在播放页：左侧随机与右侧循环合并为左侧单 `PlayModeButton`，`PlayMode` 用 `order / loopAll / loopOne / shuffle` 四个不同字符串并持久化，单键循环切换；顶栏「播放队列」按钮移至下方右侧，顶栏保留歌曲信息 / 歌词 / 均衡器。
- 正在播放标记与点击行为：当前播放歌曲行尾替换为三条竖线跳动动画 `PlayingBarsIndicator`（`Timer.periodic(40ms)` 步进 + `CustomPaint`，避免无限 `AnimationController.repeat` 导致测试 `pumpAndSettle` 超时），不再显示 `⋮`；列表点击当前播放曲目（按 id+path 判定）只打开播放页并保持进度、不重新起播，点击其他曲目正常播放。
- 文案与清理：歌单相关文案统一为「我的歌单」；移除全部外部参考播放器相关提示、注释、文档与旧 REA 分析报告（`docs/analysis/rea-inspect-*` 已删除，全仓相关关键词零命中）。
- 测试与验证：新增 `test/library_revamp_ui_test.dart`（4 项：PageView 滑动切换与持久化恢复、歌曲 / 专辑 / 歌手定位与跳动标记、当前歌曲点击不重播）与 `test/playlist_revamp_ui_test.dart`（2 项：3 列九宫格、添加抽屉搜索 / 格式筛选 / 全选当前）；全量 `flutter test --no-pub` **248 项**全部通过，`flutter analyze --no-pub` 0 error / 0 warning（仅既有 info）。

### 16. 扫描过滤、启动缺失文件清理与跳动标记沉底

- 录音/语音过滤（`audio_file_scanner.dart` 的 `isLikelyRecordingOrVoice`，接入 `rowsFromSongs` 与 `rowsFromLocalPaths`）：
  - 目录信号：`Recordings` / `Sound Recorder` / `Voice Recorder` / `Voice Memos` / `Call Recordings` / `Ringtones` / `Notifications` / `Alarms`，任意含 `录音` 或 `语音` 的目录段，以及 `voice` / `voice2` 等；不解码/不误伤 `MicroMsg/Download`。
  - 文件名/标题信号：`Recording 1`、`Voice Memo`、`REC_2024...`、`新录音 3`、`微信语音`、纯时间戳文件名等。
  - 弱标签短音频：时长 ≤15 秒、无内嵌/封面、无歌手且标题为空/未知/等于文件名时过滤；带歌手、封面、曲目号或长时长则保留，避免误删普通音乐与损坏/无标签的本地测试文件。`listAudioFilesRecursive` 仍只负责扩展名遍历，由入库转换阶段统一过滤。
- 启动存在性校验（`TrackFileChecker` / `NativeTrackFileChecker`、`MainActivity.kt` 的 `missingPaths`、`LibraryNotifier.pruneMissingFiles`、`home_page.dart` 的 `_bootstrapStartup`）：
  - 启动 post-frame 先批量校验曲库路径是否存在，缺失项经 `LibraryRepository.deleteTracks` 删除并级联清理我的歌单、最近播放与 `player_state` 队列快照；随后刷新我的歌单/最近播放，最后才恢复上次播放队列（不自动播放）。
  - 原生端 `content://` 通过 `openAssetFileDescriptor` 探测（`FileNotFoundException` 视为缺失），`file://`/本地路径用 `File.exists`；无音频读取权限、`SecurityException` 或其它异常保守视为存在；测试环境 `NativeTrackFileChecker` 直接返回空集合（widget 测试使用假路径不被误删），可通过 `trackFileCheckerProvider` override 注入假实现测试。
  - 首次扫描/添加也会过滤录音；后续若源文件被删除，下次启动自动移除。
- 跳动标记沉底（`PlayingBarsIndicator` / `_BarsPainter`）：三条竖线底端画笔圆头安全边距固定在同一基线（`bottom = height - strokeWidth/2`），高度随相位变化，仅顶端上下跳动，形成沉底均衡器样式；仍使用 `Timer.periodic(40ms)` 步进，不使用无限 `AnimationController.repeat`。
- 测试：新增 `test/library_maintenance_test.dart`（8 项）：录音/语音目录、文件名、弱标签短音频过滤，普通音乐与 `MicroMsg/Download` 不误伤；`rowsFromSongs` 过滤与去重；`rowsFromLocalPaths` 临时目录过滤；`pruneMissingFiles` 级联清理我的歌单/最近/队列快照；无缺失不删除与测试环境原生校验返回空；HomePage 启动先清理再恢复队列且不自动播放。同步调整 3 处过短无标签测试 fixture 时长到 180000ms。全量 `flutter test --no-pub` 共 **256 项**全部通过，`flutter analyze --no-pub` 0 error / 0 warning（仅既有弃用/风格 info 与新增测试的 `material.dart` 弃用 info）。

### 17. 添加歌曲抽屉歌单归属提示与九宫格去卡片

- 添加歌曲抽屉（`playlist_detail_page.dart` 的 `_AddTracksSheet`）：每首歌勾选框左侧以小字显示该曲目已加入哪些我的歌单（`已加入：歌单A、歌单B`，未加入显示 `未加入歌单`），长文本最多两行省略并带 Tooltip；仅提示不限制勾选，整行点击与 Checkbox 均可勾选/取消。数据来自 `LibraryRepository.playlistNamesByTrack()`（按歌单列表顺序汇总 trackId → 歌单名）与 `playlistMembershipProvider`（随 `playlistsProvider` 与曲库曲目数变化自动刷新）。
- 我的歌单九宫格（`home_page.dart` 的 `_PlaylistCard`）：移除 `AppColors.surface` 卡片背景、圆角边框与内边距，改为透明 Material + InkWell 直接渲染拼贴封面、名称、数量时长与菜单。
- 测试：`test/playlist_revamp_ui_test.dart` 增加歌单归属提示与不限制勾选用例，并断言九宫格内无卡片背景 Material；全量 `flutter test --no-pub` 共 **257 项**全部通过，`flutter analyze --no-pub` 0 error / 0 warning。

### 18. 应用内 OTA 更新与打包上传流程

- 更新服务（`lib/data/services/update_service.dart`，注入点 `lib/state/update_provider.dart` 的 `updateServiceProvider`）：默认清单 `https://github.com/wadv-code/wplayer/releases/latest/download/version.json`（支持 `--dart-define=UPDATE_MANIFEST_URL=...` 覆盖），清单与 APK 的 GitHub 直链在设置页开启代理后由客户端内部经可编辑代理地址（默认 `https://edgeone.gh-proxy.org/`，开关默认关闭）访问并支持失败回退直连，`version.json` 本身只保存 GitHub 原链；`check()` 带时间戳防缓存，按基础构建号比较（兼容分 ABI 打包的 `1000 * ABI 序号` 偏移），校验状态码 200 / JSON Map / `versionCode>0` / `versionName` 非空 / 至少存在 `url` 或 `urls`，`versionCode` 不高于当前版本返回 `null`；`UpdateInfo.urls` 按 ABI（`arm64-v8a` / `armeabi-v7a` / `x86_64`）提供下载地址，`urlForAbi()` 按设备 ABI 选择、未命中回退 `url`（`Abi.current()` 映射，测试可注入 `abiReader`）；`download()` 解析当前架构地址并写入 `update/wplayer-<versionName>-<abi>.apk`，校验 ≥1MB 且前两字节为 `PK`，完整包直接复用，先写 `.part` 校验后重命名，近 500ms 平均速率，取消提示“已取消下载”；`install()` 在 Android 请求 `Permission.requestInstallPackages`，未授权提示在系统设置中允许「知音阁」安装应用，再经 `OpenFilex` 拉起系统安装器，失败抛 `UpdateException`。
- 更新弹窗（`lib/ui/widgets/update_dialog.dart`）：`showUpdateDialog(context, service, info, {accent})` 先显示确认弹窗（发现新版本、`当前版本 → 新版本`、更新说明、强制更新提示、稍后 / 立即更新），确认后显示不可点外关闭的下载弹窗（进度条、已下载/总量、速率与剩余时间、取消/重试/错误状态），完成返回本地 APK 路径并调用安装；安装未启动时弹窗说明原因（安装包已下载无需重下）。
- 设置页与启动检查：设置页「关于」分组新增「检查更新」（副标题「检查服务器是否有新版本」，点击提示“正在检查更新…”→ 已最新提示“已是最新版本” / 有更新弹更新弹窗 / 异常提示原因）；`home_page.dart` 新增 `autoCheckUpdateProvider`（`FLUTTER_TEST` 下为 false），启动 post-frame 延迟 3 秒静默调用 `service.check()`，有更新则弹窗，异常静默不打扰。`AndroidManifest.xml` 增加 `REQUEST_INSTALL_PACKAGES`。
- 发布脚本与 GitHub Release：`打包发布.bat` → `tool/release.ps1`（参数 `Bump` 默认 patch / `Version` / `Notes` / `Force` / `ServerBase` 默认 `https://github.com/wadv-code/wplayer/releases/download` / `DryRun`），解析 `pubspec.yaml` 版本并递增 buildNumber，同步更新 `brand_logo.dart` 的 `kAppVersion`，失败恢复两者；调用 `tool/build_release.ps1`（不传 `-SingleArm64`，按 `--split-per-abi` 构建全部架构），复制三个 APK 为 `updates/wplayer-<versionName>-arm64-v8a.apk` / `-armeabi-v7a.apk` / `-x86_64.apk` 并写 `updates/version.json`（`versionCode/versionName/url/urls/notes/force`，`urls` 映射各架构地址、`url` 为 arm64-v8a 兜底，无 Notes 时沿用上次或默认“修复已知问题，优化使用体验。”）。`.github/workflows/release.yml` 在推送 `v*` 标签时触发：校验标签与 pubspec 版本一致，从 Secrets（`ANDROID_KEYSTORE_BASE64` / `ANDROID_KEYSTORE_PASSWORD` / `ANDROID_KEY_ALIAS` / `ANDROID_KEY_PASSWORD`）还原 release keystore 与 `android/key.properties`，跑测试、构建全部架构 release（通过 `-DartDefines UPDATE_MANIFEST_URL=...` 指向当前仓库 Releases），生成带 `urls` 的 `version.json` 并用 `gh release create --latest` 上传三个架构 APK 与 `version.json`，标签附注作为更新说明；`android/app/build.gradle.kts` 支持 `android/key.properties` 正式签名（缺省回退 debug）。自建服务器与 FTP 上传流程已移除/忽略，不再依赖自建更新服务器。
- 测试与验证：新增 `test/update_service_test.dart`（13 项：`UpdateInfo.fromJson` 与容错、`urls` 多架构解析与 `urlForAbi`/`resolveDownloadUrl` 选择兜底、`DownloadProgress.fraction/remaining` 含超出总量夹紧、`check()` 有更新/同版本/低版本/格式错误/非200/网络失败中文提示/仅 urls 清单、注入版本读取器、设置页已最新/有更新弹窗/失败提示、测试环境关闭启动自动检查）；全量 `flutter test --no-pub` 共 **270 项**全部通过，`flutter analyze --no-pub` 0 error / 0 warning（仅既有及新增 `material.dart` 弃用 info 与既有风格 info），`flutter build apk --debug --no-pub` 构建成功；`tool/release.ps1 -DryRun` 与 `-DryRun -Bump minor` 输出 `1.0.0+1 -> 1.0.1+2` / `1.1.0+2` 且未修改文件。

