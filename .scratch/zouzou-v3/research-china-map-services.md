# 调研：国内免费的“附近 POI 反向地理编码 + 关键词周边搜索”方案

> 历史调研快照。本文的“现状”、服务配额和测试结论均指 2026-11-10 当日。其后的 2026-11-11 方案见[高德接入存档](../../docs/archive/amap-setup.md)；现行方案见 [MapKit 接入说明](../../docs/mapkit-setup.md)。未重新核验第三方配额或价格。

- 调研日期 / 一手来源访问日期：2026-11-10
- 适用前提：个人开发者、个人自用、低频请求、上海；本 App 底图 OpenFreeMap（OSM）、路线 Valhalla、搜索 Photon，坐标均为 WGS-84
- 目标能力：（A）地图中心大头针停下后反向地理编码，返回微信“发送位置”式的密集附近 POI 列表；（B）关键词搜索，附近结果优先
- 说明：官方配额会变，下文数字均为访问当日页面原文；标“实测”的结论来自本机请求，标“不确定”的项目本次没有拿到一手依据

## 1. 结论速览

| 方案 | 免费额度（个人） | 附近 POI 能力（A） | 关键词搜索（B） | 坐标系 | key / 认证 | 主要风险 |
|---|---|---|---|---|---|---|
| Apple MapKit 原生 | 没有公开配额；实测约 50 次请求后触发 loadingThrottled，约 35 s 后恢复 | iOS 26 实测：`MKLocalPointsOfInterestRequest` **报错**（MKError 5 / GEOError -10）；反向地理编码**只返回 1 条**；用多类别 `MKLocalSearch` 可以拼出列表（陆家嘴 300 m 内 101 条，张江 28 条），但 100 m 内很稀疏 | **好**：`MKLocalSearchCompleter` 支持拼音、汉字，附近优先，每次 10 条；`MKLocalSearch` 每次 25 条 | **实测 GCJ-02**（输入和输出都是） | 不需要 key，不需要 entitlement | 限流阈值未公开；没有附近列表接口；数据源官方未写明；真机和个人签名未验证 |
| 高德 Web 服务 | 个人**认证**开发者，**按月**计：基础 LBS（含逆地理）150,000 次/月；基础搜索（关键字、周边、输入提示）**5,000 次/月** | 逆地理 `extensions=all` 返回 pois、aois，radius 0–3000 m；周边搜索 v5 radius ≤ 50 km，按距离排序，每页 ≤ 25 条 | 输入提示带 `location` 时附近优先；关键字搜索 v5 | GCJ-02（“高德坐标”） | 需要 key + 个人实名认证；限非商业 | 搜索配额每月只有 5,000 次；2025-05-20 起执行新定价；官方转换接口只支持“其他坐标→高德”，没有反向转换 |
| 腾讯位置服务 WebService | 个人开发者**按日**计：逆地址解析 6,000 次/日；关键词输入提示 6,000 次/日；地点搜索、周边推荐 explore 各 **200 次/日**；并发均为 5 | 逆地址解析 `get_poi=1`，`poi_options=policy=5`（位置共享场景）**最多 20 条**，radius 1–5000 m；`explore` 接口无需关键词即可列周边热门地点 | 输入提示带 `location` 时近处优先，每页 ≤ 20 条，单个查询最多 100 条；地点搜索 `boundary=nearby`，半径 10–1000 m | GCJ-02 | 需要 key；个人注册后即获个人额度（是否强制实名：不确定） | 地点搜索每天只有 200 次；企业或商业使用必须办理商业授权 |
| 天地图 | 有配额，但具体数字只能在控制台看（**不确定**） | 逆地理只返回**最近的 1 个 POI**；周边搜索 `queryType=3`，半径 ≤ 10 km，每次 1–300 条 | 地名搜索 V2.0 | CGCS2000（EPSG:4490），与 WGS-84 只差厘米级，可以直接当 WGS-84 用 | 需要 key（tk）；分个人/企业 | 商铺类 POI 密度和时效：**不确定**（本次没有 key，未实测） |
| 百度地图 | 个人：逆地理 **300 次/日**；地点检索 **100 次/日**；并发 3 | 逆地理 v3 可带 `extensions_poi=1` 返回 POI | 地点检索、圆形区域检索 | 默认 BD-09；输入可以传 `wgs84ll`，输出只能选 bd09ll、bd09mc、gcj02ll | 需要 ak | 免费额度最低；没有 WGS-84 输出，需要做两次转换 |
| Photon（现状） | 公共实例合理使用 | 实测：张江只返回 9 条，以道路、小区为主；陆家嘴、人民广场返回 14 条，混有道路、公交站、银行、剧场 | 实测“星巴克”带 lat/lon 偏置：最近一条在 5.6 km 外，而 MapKit 在 1 km 内找到 6 家以上 | WGS-84 | 不需要 | OSM 在上海的商铺、写字楼覆盖稀疏，达不到“微信式”密度 |

## 2. 各方案详情

### 2.1 Apple MapKit 原生

#### 2.1.1 一手文档（developer.apple.com，2026-11-10 访问）

- `MKLocalPointsOfInterestRequest`（iOS 14+）：可以用中心点 + radius，或用矩形 region 取附近 POI，并可按 `MKPointOfInterestFilter` 过滤。文档**没有任何区域可用性说明**，也没写最大半径（`maxRadius` 只说明是“最大可用距离”）。
- `MKReverseGeocodingRequest`（iOS 26+）是新的反向地理编码接口。`CLGeocoder` 在 iOS 26 标记为 deprecated，并指向 `MKReverseGeocodingRequest`。
- 限流：
  - CLGeocoder 文档写明“Geocoding requests are rate-limited for each app… you should not send more than one geocoding request per minute”。
  - `MKError.Code.loadingThrottled` 的说明是“data throttling is in effect… if an app makes frequent requests for data over a short period of time”。
  - **官方没有公开具体阈值**，也没有区分“按设备”还是“按 App”。
- 坐标约定：`CLLocationCoordinate2D` 的文档写明“specified using the WGS 84 reference frame”。文档**没有提到中国大陆的 GCJ-02 行为**（实测结果见 2.1.3）。
- key 与费用：原生 MapKit 文档没有 key 或 token 的概念。Apple 只对 MapKit JS 和 Snapshots 公布了免费额度（developer.apple.com/maps/web：每个开发者账号每天 250,000 次地图加载、25,000 次服务调用），**原生 MapKit 没有公开的配额或定价**。
- 中国大陆数据来源：Apple 文档没有说明（**不确定**）。返回数据的命名风格与国内图商一致。
- Apple 开发者论坛：本次运行环境的网页搜索不可用，没有检索论坛（**未覆盖**）。

#### 2.1.2 iOS 实测环境

- 2026-11-10，iOS 26.2 模拟器（iPhone 17 Pro）。
- 在 `ZouZouTests` 里临时加 Swift Testing 测试，用 `xcodebuild test -testLanguage zh-Hans -testRegion CN` 运行；测试宿主是本 App（走走.app）。跑完已用 `git checkout` 恢复文件，没有改动工程。
- 中心点按 App 的实际流程处理：MapLibre 给出 WGS-84 坐标 → 本地转成 GCJ-02 → 发起请求。
- 张江：WGS 31.2035,121.5880，对应 GCJ 31.201287,121.592204。
- 陆家嘴：WGS 31.2397,121.4998，对应 GCJ 31.237686,121.504233。

#### 2.1.3 iOS 实测结果

**(1) `MKLocalPointsOfInterestRequest`：在 iOS 上同样不可用**

- 测试组合：
  - radius 取 100 / 300 / 1000 m；
  - `pointOfInterestFilter` 取 nil、`.includingAll`、`including([.restaurant, .publicTransport])`；
  - 另加 `coordinateRegion` 初始化方式（500 m）。
- 结果：两个中心点的全部组合都失败，错误为 `MKErrorDomain Code=5`，`userInfo["MKErrorGEOError"] = -10`。与 macOS 结果一致。
- 推断：该接口在中国大陆区域不提供服务。官方没有书面说明，这一点属于实测结论。

**(2) 反向地理编码：只返回 1 条，不是列表**

| 输入 | `MKReverseGeocodingRequest` | `CLGeocoder.reverseGeocodeLocation` |
|---|---|---|
| 张江 GCJ | 1 条：“张江镇｜中国上海市浦东新区”，坐标是镇中心（31.0794,121.605，距输入 13.6 km） | 1 条：“张江镇”，areasOfInterest=["华东师范大学第二附属中学"] |
| 张江 WGS（未转换） | 1 条：“科苑路” | 1 条：“科苑路”，aoi=["中国科学院上海药物研究所"] |
| 陆家嘴 GCJ | 1 条：“银城中路辅路”，距输入 6 m | 1 条：“银城中路辅路”，aoi=["小陆家嘴商圈"] |
| 陆家嘴 WGS（未转换） | 1 条：“上海东方明珠230空中酒店”（地址带“陆家嘴地铁站1号入口步行220米”） | 同左，aoi=["东方明珠广播电视塔"] |

结论：反向地理编码只能当作附近列表的“第一项 = 大头针所在位置”（GLOSSARY 对“附近地点”的定义），给不出 POI 列表。返回的名称粒度不稳定，有时是道路，有时是镇。

**(3) 替代方案：`MKLocalSearch` 多类别词并发拼列表**

- 设置：600 m region，`resultTypes = .pointOfInterest`，`regionPriority = .required`。
- 10 个词并发：大厦、小区、地铁站、餐厅、公司、超市、酒店、银行、学校、公交站。
- 10 个请求合计耗时 0.4–0.5 s。

| 中心 | 各词条数（失败的词标“无结果”，即 `MKError 4 / GEOError -8`） | 合并去重后 | ≤100 m | ≤200 m | ≤300 m |
|---|---|---|---|---|---|
| 张江 | 餐厅 24、公司 16、学校 4、公交站 4、小区 3、超市 3、酒店 2；大厦、地铁站、银行无结果 | 56 | 1 | 7 | 28 |
| 陆家嘴 | 餐厅 25、公司 25、大厦 25、银行 21、超市 9、酒店 7、小区 6、公交站 6、地铁站 1、学校 1 | 126 | 1 | 26 | 101 |

- 按距离排序后，前几项就很像微信的列表：
  - 陆家嘴：90 m 中国银行(中银大厦支行)、112 m 中银大厦D区、114 m 中银大厦、123 m 罗森、139 m 和府捞面(东方浮庭店)、161 m 国金中心商场的多家餐厅、178 m 国金中心二期北塔楼、195 m 汇丰办公大厦、195 m 东方浮庭（小区）……
  - 张江：91 m 华师大二附中食堂、108 m 华东师范大学第二附属中学、158 m 浦建集团、163 m 张江高科实验小学、180 m 公交站“祖冲之路牛顿路”……
- 不足之处：
  - 每个词最多 25 条，且是按相关度召回，不是按距离召回。商圈里 25 条很快就满了，所以最近的那批点不一定被取到。
  - 100 m 内两个点都只有 1 条，**大头针正下方的楼、门牌密度明显不如微信**。
  - “地铁站”在张江 600 m 内无结果（张江高科站在更远处），在陆家嘴只召回 1 个。
  - 每次大头针停下就要发 N 个请求，会快速消耗限流额度（见下）。

**(4) 限流实测**

- 顺序发 `MKLocalSearch`（每次约 0.6 s）：**第 51 个请求开始返回 `MKErrorDomain 3`（loadingThrottled），GEOError -3**，此时距开始 29.4 s。之后每 5 s 重试一次，**约 35 s 后恢复**。
- 推测是“约每 60 s 50 次”的滑动窗口（**推测，未经官方证实**）。作用范围是按设备还是按 App：**不确定**。
- 对本 App 的影响：如果每次停下发 10 个类别请求，约 5 次拖动就会被限流。需要做到：
  - 把类别减到 4–6 个；
  - 停止拖动后防抖 ≥ 0.5 s；
  - 位移小于约 50 m 时复用上次结果；
  - 被限流时退回反向地理编码的单条结果，或退回 Photon。

**(5) `MKLocalSearchCompleter`（输入提示）：效果很好**

- 设置：region 为张江 3 km，`resultTypes = [.pointOfInterest, .address]`。

| 输入 | 返回（前若干条） |
|---|---|
| `xing` | 10 条：星巴克臻选(浦东嘉里城店)、上海新国际博览中心、兴业太古汇、行知路(7号线)、星中路(9号线)……（拼音首字匹配，范围偏全市） |
| `星` | 10 条：上海星荟中心、星展银行大厦、星之健身(张江店)、星创科技广场(张江镇申江路5005弄)…… |
| `星巴` / `xingbake` | 都是 10 条，**全部是张江本地门店**：星巴克(张江创新园店)、(碧波路店)、(联想大厦店)、(浦东软件园店)…… |
| `zhangjiang` / `张江地铁` | 张江、张江高科(2号线)、张江路(13号线)及各个出入口、张江科学会堂…… |

- 支持全拼和汉字；输入越具体，附近结果越靠前。每次最多返回 10 条。
- `MKLocalSearch.Request(completion:)` 可以把选中的提示项解析成坐标。本轮它被前面的限流测试波及而报错 3，但同类的 `MKLocalSearch` 在限流解除后正常返回。
- completer 本身的请求是否计入同一个限流窗口：**不确定**。

**(6) 坐标系再核对**（限流解除后重跑；参照坐标取自 OSM，为 WGS-84）

| 地点 | Apple 返回 | 与 OSM 原始坐标距离 | 与 OSM 转 GCJ 后距离 | Apple 结果 GCJ→WGS 后与 OSM 距离 |
|---|---|---|---|---|
| 东方明珠广播电视塔 | 31.239703,121.499718 | 492 m | 27 m | 27 m |
| 上海中心大厦 | 31.233510,121.505366 | 437 m | 44 m | 44 m |
| 上海人民广场（面状地物，取点不同） | 31.228827,121.475213 | 503 m | 200 m | 201 m |

另外，输入未转换的 WGS 坐标时，反向地理编码会偏移到约 480 m 外的地点（见 (2)）。

结论：**在 iOS 上，MapKit 的搜索和地理编码接口在中国大陆同样按 GCJ-02 解释输入、返回 GCJ-02**，与 `CLLocationCoordinate2D` 文档中“WGS 84”的表述不一致。经本地 GCJ→WGS 迭代反解后，与 OSM 的残差为数十米，与 OSM 自身的取点差异处于同一量级，可以正确叠加到 MapLibre/OpenFreeMap 底图上，也可以交给 Valhalla。

#### 2.1.4 与现有底图、定位的关系

- `ZouZou/MapView.swift` 使用 `MLNMapView` 加载 OpenFreeMap liberty 样式，地图中心和标注都是 OSM 的 WGS-84 坐标。MapKit 结果必须在适配器内先转成 WGS-84，再进入领域模型 `Coordinate`。
- `CLLocationManager` 输出 WGS-84：依据 Apple 文档对 `CLLocationCoordinate2D` 的“WGS 84 reference frame”说明。本 App v1/v2 在上海把定位点直接画在 OSM 底图上没有出现约 500 m 的偏差，这与该前提一致（这是间接佐证，本次没有对真机定位单独做实验）。模拟器的定位是 Xcode 或 `simctl location` 注入的值，原样返回，坐标系取决于注入方。本次探针没有注入定位，日志里出现过一次 `kCLErrorDomain 0`，与 MapKit 请求无关。
- 结论：现有链路（定位 WGS → MapLibre WGS → Valhalla WGS）不变；只需在“MapKit 适配器”的出入口各做一次 WGS↔GCJ 转换，并在中国境外时跳过转换。

#### 2.1.5 entitlement / key / 不上架

- 本次测试以本 App 作宿主、在模拟器里用开发签名运行，没有添加任何 capability、entitlement 或 key，所有 MapKit 搜索请求都可用（实测）。
- 个人真机调试（Personal Team 签名、不上架）：Apple 文档中没有找到与签名或上架状态挂钩的 MapKit 限制，但本次**没有在真机上验证**（**不确定**）。
- 限流归属：按 App、按设备还是按开发者账号，**不确定**。

#### 2.1.6 MapKit 能否单独承担 v3

- **关键词搜索（B）：能。** Completer 负责输入提示，支持拼音、汉字，附近优先；MKLocalSearch 负责提交搜索。两者都不需要 key，数据密度高。条件是做防抖并在本地做坐标转换。
- **附近列表（A）：只能勉强拼出，达不到微信体验。** 缺三块：
  1. 中国大陆没有“按中心点列附近 POI”的接口，`MKLocalPointsOfInterestRequest` 报错 5 / -10；
  2. 反向地理编码只给 1 条结果；
  3. 用多类别搜索拼列表时，召回按相关度而不是距离，每个词最多 25 条，大头针正下方 100 m 内很稀疏，而且每次停下要发多个请求，很快触发约 50 次/分钟的限流。

### 2.2 高德开放平台

来源：`https://lbs.amap.com/upgrade`（产品定价 → 基础服务配额说明，2026-11-10）原文：

| 服务组 | 个人认证开发者（月配额） | 企业认证开发者 | 企业 + 技术服务许可 |
|---|---|---|---|
| 基础 LBS（含**逆地理编码**、坐标转换、路径规划等；API/JS/Android/iOS/小程序共享） | 150,000 | 3,000,000 | 9,000,000 |
| 基础搜索（关键字、**周边**、多边形、ID、**输入提示**；同样多端共享） | **5,000** | 50,000 | 500,000 |

- 页面写明“平台新定价策略，将于 2025年5月20日 起陆续执行”；免费额度的适用对象是“非商业目的使用的个人认证开发者”，企业认证开发者只有 1 年免费月配额。超出配额后按 30 元/万次付费。
- **iOS SDK 不另给配额**：配额表写明“配额共享平台：API、JS、Android、iOS、微信小程序”，即 SDK 与 Web API 共用同一份。
- QPS：流量限制说明页（最后更新 2024-07-15）只写“QPS 配额信息，请在控制台查看”，没有公开数字（**不确定**）。
- 逆地理 `/v3/geocode/regeo`（页面更新于 2026-02-02）：`extensions=all` 时返回 `pois`（含 id、name、type、distance、direction、location）和 `aois`；radius 0–3000 m，默认 1000；`poitype` 可按类型码过滤；`homeorcorp` 可调整居家或公司类的排序。文档没写 pois 的条数上限（**不确定**）。
- 周边搜索 2.0 `/v5/place/around`（页面更新于 2026-07-15）：radius 0–50000 m，`sortrule=distance`，page_size 1–25，同一条件翻页最多取 200 条。
- 输入提示 `/v3/assistant/inputtips`：传 `location` 后附近结果优先，但**只在 city 不为空时生效**；可用 `citylimit` 限定城市。
- 坐标系：文档统一称“高德经纬度坐标”（即 GCJ-02）。坐标转换 API 的 `coordsys` 只能把 gps、mapbar、baidu 转成高德坐标，**没有 GCJ→WGS 的官方接口**。
- 是否需要实名：免费额度列名为“个人认证开发者”，所以要拿到上述额度需要完成个人认证。未认证账号的额度是多少：**不确定**。

### 2.3 腾讯位置服务

来源：配额说明 `https://lbs.qq.com/dev/console/quotaImprove`（页面标注“最近更新时间：2025.11.13”，2026-11-10 访问）。

| 接口 | 个人开发者：日 PV / 并发 |
|---|---|
| 逆地址解析 `/ws/geocoder/v1/?location=*` | 6,000 / 5 |
| 地点搜索 `/ws/place/v1/search` | **200** / 5 |
| 周边推荐 explore `/ws/place/v1/explore` | **200** / 5 |
| 关键词输入提示 `/ws/place/v1/suggestion` | 6,000 / 5 |
| 坐标转换 `/ws/coord/v1/translate` | 6,000 / 5 |

- 身份规则原文：个人开发者是“因个人学习、非企业或组织使用，注册之后将获得‘个人开发者’额度”；企业或其他非公益机构必须办理商业授权。额度由账号下所有 key 共享。
- 逆地址解析文档：输入 `location=lat,lng` 为 **GCJ02 坐标系**。`get_poi=1` 返回周边 POI；`poi_options=radius=1..5000`。`policy=1/2/3` 最多返回 10 条，`policy=4/5` 最多 20 条，其中 **policy=5 是“位置共享场景，用户经常用于发送位置、位置分享等场景的热门地点优先排序”**，与微信“发送位置”是同一类场景（微信本身也使用腾讯地图）。
- 地点搜索：`boundary=nearby(lat,lng,radius[,auto_extend])`，radius 10–1000 m，page_size ≤ 20，最多 200 条。
- 输入提示：传 `location` 后，“类别词（如酒店、餐馆）”的近处结果靠前；`region_fix=1` 可限制在当前城市；page_size 1–20，单个查询最多 100 条。
- 是否必须实名认证：配额页只写“注册之后”即获得个人额度（**不确定**是否另需实名）。WebService key 是否支持签名校验来防止泄露：本次未核实（**不确定**）。

### 2.4 天地图

- 来源：`http://lbs.tianditu.gov.cn/server/guide.html`、`authorization/authorization.html`、`server/search2.html`、`server/geocoding.html`（2026-11-10）。
- 配额：官方只写“对个人开发者和企业开发者服务调用量做了配额限制”，并区分个人/单位用户。具体数字没有公开在文档页（**不确定**，需登录控制台查看）。
- 逆地理 `/geocoder?type=geocode`：返回 formatted_address 和 addressComponent，其中只有**单个**最近 POI（`poi`、`poi_distince`）以及最近道路，**不提供 POI 列表**。
- 地名搜索 V2.0 周边搜索（`queryType=3`）：必须给 keyWord，`queryRadius` 在 10 km 以内，count 1–300，可按 `dataTypes` 分类码筛选。不带关键词能否列出周边：按文档 keyWord 为必填项，因此不能。
- 坐标系：WMTS GetCapabilities 实测 `SupportedCRS = urn:ogc:def:crs:EPSG::4490`，即 CGCS2000。CGCS2000 与 WGS-84（G1150 等实现）的差异在厘米级，对选点和路线规划可忽略，**无需做加偏或纠偏转换**，可以与 OSM 直接混用。
- POI 质量：本次没有 tk，未实测（**不确定**）。

### 2.5 百度地图

- 来源：`https://lbsyun.baidu.com/cashier/quota`（2026-11-10）。个人开发者：逆地理编码 300 次/日、地点检索 100 次/日、地理编码 5,000 次/日，并发都是 3。
- 坐标：逆地理 v3 的 `coordtype` 输入支持 bd09ll、bd09mc、gcj02ll、**wgs84ll**；`ret_coordtype` 输出只有 gcj02ll、bd09mc，默认 bd09ll，**没有 WGS-84 输出**。BD-09 是在 GCJ-02 上再做一次偏移。
- 结论：免费额度最低，坐标链路最长，本 App 不考虑。

### 2.6 Photon（现状）实测

请求日期 2026-11-10，`https://photon.komoot.io/reverse` 与 `/api/`：

- 张江 `lat=31.19&lon=121.62&limit=20` 返回 9 条：申江路、中环路、中科路、华夏高架匝道、顺和路、公交站“中科路张江路”、河道“小张家浜”、川杨新苑一期/二期（landuse）。没有商铺、写字楼或地铁站。
- 陆家嘴 31.2397,121.4998（radius=0.5 km）返回 14 条：主要是道路和匝道，另有罗森、中国银行、中银大厦、地铁出入口“5”、一个观景点。
- 人民广场 31.2304,121.4737 返回 14 条：道路、公交站、大世界、几个剧场、银行、ATM、港陆广场。
- 关键词“星巴克”带张江位置偏置返回 10 条，最近一家在约 5.6 km 外（141°方向的 121.6577,31.1414）。MapKit 同样的查询在 1–2 km 内给出 6 家以上。
- 结论：Photon 适合作为 WGS-84 的道路或地名兜底；POI 密度和类型构成离“微信式”列表差距很大。

## 3. GCJ-02 服务与 OSM 底图、Valhalla 混用

- **偏移量级**（用标准 WGS→GCJ 公式在本次三个上海点计算）：GCJ = WGS + 约（Δlat −0.0020°，Δlon +0.0042~+0.0045°），**直线距离约 470–480 m**，方向大致向东偏南。不转换时，POI 会落在错误的街区，Valhalla 的终点也会吸附到错误的道路上。
- **需要的转换链路**：
  1. 大头针中心取自 MapLibre，是 WGS-84。先在本地做 **WGS→GCJ**（闭式公式，纯本地计算，不必调用服务端转换接口），再去请求高德、腾讯或 Apple。
  2. 返回的 POI 坐标是 GCJ-02。在本地做 **GCJ→WGS**（没有闭式解，常用做法是以 WGS→GCJ 为正向函数做 2–5 次迭代反解，残差可以降到亚米级）后，再画到 OSM 底图上并交给 Valhalla。
  3. 判断“是否在中国境内”决定是否需要转换（常见的是粗略矩形判断；上海不受边界误判影响）。在中国境外调用 MapKit 时不应转换。
- 腾讯、高德官方的坐标转换接口都只支持“其他坐标→自家 GCJ”，没有反向转换，所以 GCJ→WGS 只能在本地实现。
- 合规：GCJ→WGS 反解在国内法规层面的定性，本次没有查到一手依据（**不确定**）。对个人自用 App，实际风险较低，但不宜把反解后的坐标对外分发。
- 可以绕开转换的方案只有两种：天地图（CGCS2000 ≈ WGS-84）和 Photon（WGS-84），但它们恰好在“附近 POI 列表”这项能力上最弱。
- 架构影响：转换应只放在服务适配器内部，使领域模型保持 WGS-84，与 `docs/ARCHITECTURE.md` 中“供应商类型不出现在领域模型中”的约束一致。

## 4. 针对本 App 的推荐（2026-11-10 补充 iOS 实测后更新）

**推荐方案：关键词搜索（B）改为由 Apple MapKit 承担，附近列表（A）由腾讯逆地址解析承担，MapKit 多类别拼接作为降级；坐标转换集中在适配器内。**

- **（B）搜索**
  - 输入提示用 `MKLocalSearchCompleter`：拼音和汉字都能用，附近门店优先，不需要 key。
  - 用户选中或提交时，用 `MKLocalSearch`（带 completion 或 query，region 取当前视野）解析坐标。
  - 结果在本地做 GCJ→WGS 转换。
- **（A）附近列表**
  - 首选：腾讯 `ws/geocoder/v1?get_poi=1&poi_options=policy=5;radius=…`。每次最多 20 条，按“发送位置”场景排序，个人开发者每天 6,000 次。
  - 第一项 = 大头针位置本身：取腾讯返回的 address 或 formatted_addresses，也可以取 Apple 反向地理编码的单条结果。
  - 降级：腾讯失败或额度用尽时，改用 MapKit 发 4–6 个类别词并发，合并后按距离排序。被 Apple 限流时，再退回 Photon。
- **如果不想引入任何第三方 key**：可以只用 MapKit。搜索体验基本不受影响；附近列表在商圈里可用（陆家嘴 300 m 内有 101 条），在园区、住宅区偏稀（张江 200 m 内只有 7 条），并且要严格控制每次停下的请求数（≤ 5），以避开约每分钟 50 次的限流。

理由：

1. MapKit 在 iOS 上实测：`MKLocalPointsOfInterestRequest` 在大陆报错，反向地理编码只给 1 条，所以它**不能单独提供微信式附近列表**。腾讯 policy=5 正是为这个场景设计的。
2. MapKit 的 completer 免费、不需要 key，上海的中文数据密度高（与国内图商同级），用它做搜索比腾讯的输入提示（每天 6,000 次）和地点搜索（每天 200 次）更省事，也减少了发给第三方的数据。
3. MapKit 和腾讯都是 GCJ-02，可以共用同一套 WGS↔GCJ 转换代码。实测转换后与 OSM 的残差为数十米，可以叠加到 OpenFreeMap 底图上并交给 Valhalla。
4. 不选：百度（额度最低、坐标链路最长）；天地图（没有 POI 列表接口、配额不透明）；高德（搜索每月只有 5,000 次，且需要实名认证）；Photon 单用（密度不足）。

需要你确认的事项：

- 是否接受引入腾讯 key，以及新的数据边界：拖动位置会发给腾讯，搜索词和位置会发给 Apple。ARCHITECTURE 中的数据边界一节需要更新。
- 腾讯个人开发者是否需要实名、key 能否开签名校验：本次未核实。
- 真机（Personal Team 签名）上的 MapKit 行为和限流归属：本次只在 iOS 26.2 模拟器和 macOS 上测过，**未在真机验证**。

## 5. 来源（访问日期均为 2026-11-10）

- 高德 产品定价与基础服务配额说明：https://lbs.amap.com/upgrade
- 高德 流量限制说明：https://lbs.amap.com/api/webservice/guide/tools/flowlevel
- 高德 地理/逆地理编码：https://lbs.amap.com/api/webservice/guide/api/georegeo
- 高德 搜索 POI 2.0：https://lbs.amap.com/api/webservice/guide/api-advanced/newpoisearch
- 高德 输入提示：https://lbs.amap.com/api/webservice/guide/api-advanced/inputtips
- 高德 坐标转换：https://lbs.amap.com/api/webservice/guide/api/convert
- 腾讯 配额说明：https://lbs.qq.com/dev/console/quotaImprove
- 腾讯 逆地址解析：https://lbs.qq.com/service/webService/webServiceGuide/webServiceGcoder
- 腾讯 地点搜索：https://lbs.qq.com/service/webService/webServiceGuide/search/webServiceSearch
- 腾讯 关键词输入提示：https://lbs.qq.com/service/webService/webServiceGuide/webServiceSuggestion
- 天地图 Web 服务 API 概述：http://lbs.tianditu.gov.cn/server/guide.html
- 天地图 开发许可说明：http://lbs.tianditu.gov.cn/authorization/authorization.html
- 天地图 地名搜索 V2.0：http://lbs.tianditu.gov.cn/server/search2.html
- 天地图 逆地理编码：http://lbs.tianditu.gov.cn/server/geocoding.html
- 天地图 WMTS GetCapabilities（EPSG:4490）：http://t0.tianditu.gov.cn/vec_c/wmts?request=GetCapabilities&service=wmts
- 百度 配额：https://lbsyun.baidu.com/cashier/quota
- 百度 全球逆地理编码 v3：https://lbsyun.baidu.com/faq/api?title=webapi/guide/webservice-geocoding-abroad-base
- Apple MKLocalPointsOfInterestRequest：https://developer.apple.com/documentation/mapkit/mklocalpointsofinterestrequest
- Apple MKReverseGeocodingRequest：https://developer.apple.com/documentation/mapkit/mkreversegeocodingrequest
- Apple MKLocalSearch：https://developer.apple.com/documentation/mapkit/mklocalsearch
- Apple CLGeocoder（限流说明、iOS 26 deprecated）：https://developer.apple.com/documentation/corelocation/clgeocoder
- Apple MKError.Code.loadingThrottled：https://developer.apple.com/documentation/mapkit/mkerror/code/loadingthrottled
- Apple CLLocationCoordinate2D（WGS 84）：https://developer.apple.com/documentation/corelocation/cllocationcoordinate2d
- Apple MKLocalSearchCompleter：https://developer.apple.com/documentation/mapkit/mklocalsearchcompleter
- Apple MKPointOfInterestFilter：https://developer.apple.com/documentation/mapkit/mkpointofinterestfilter
- Apple Maps for web（MapKit JS / Snapshots 免费额度，原生 MapKit 无对应条款）：https://developer.apple.com/maps/web/
- Photon：https://photon.komoot.io/reverse 、https://photon.komoot.io/api/
