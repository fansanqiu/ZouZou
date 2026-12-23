# 地图手势逐条验收结论（#58）

> 下文是 #58 的代码核对记录，结论和编号对应当时的基线。现行选点手势入口是 [PickerMapCamera.swift](../ZouZou/Map/Live/PickerMapCamera.swift)，测试见 [PickerMapGestureTests.swift](../ZouZouTests/Map/Live/PickerMapGestureTests.swift)。现在可点按地图兴趣点，移动与查址期间统一显示「定位中…」。归位将当前位置对准针尖并保留缩放和朝向。真机回归见 [MapKit 真机验收](mapkit-validation.md)。

依据：[地图手势设计存档](https://github.com/fansanqiu/ZouZou/blob/ebfd5d9fecfc473d28f151e5a2923228a92d2987/docs/design/r1-r6/map-gestures/design.md)第一节到第七节，以及文末「验收（真机，按这个顺序走）」1–11。
核对对象：`ZouZou/MapView.swift` 的 `RouteMapView.Coordinator`、`PlannerMapCamera`、文件末尾的三个手势识别器；单元测试在 `ZouZouTests/PickerMapGestureTests.swift`。核对基线为分支 `feat/1.2`（起点 `dc0a4e2`）。

文中的行号都相对该基线。`MapView.swift` 之后又改动过，行号已经偏移，定位时以符号名（`installPickerGestures`、`PickerPanRecognizer`、`writePinnedCamera` 等）为准。

编号沿用规格，只追加、不改号。每条写三样：验的是什么、当前实现状态、依据。状态只有三种：

- **已实现**：代码按规格写，并给出对应符号或测试；
- **有差距**：实现与规格不一致，写清差在哪；
- **只能真机确认**：代码看起来对，但手感、跳帧、系统识别器冲突只能在手机上判断。

一条可以同时是「已实现」和「只能真机确认」：逻辑写了，手感没验。

## 摘要：先要知道的六处差距

| # | 差距 | 位置 |
|---|---|---|
| 1 | 单指平移装的是系统 `UIPanGestureRecognizer`，起手阈值是系统的（约 10 pt），不是规格的 3 pt；`PickerPanRecognizer`（3 pt）和 `PickerDoubleTapDragRecognizer`（双击时间窗/距离窗）都已写好，但从未实例化 | `MapView.swift` 955–964 行 vs 1592–1712 行 |
| 2 | 双击第二下拖用的是 `UILongPressGestureRecognizer(numberOfTapsRequired: 1, minimumPressDuration: 0)`，0.25 s / 10 pt / 0.3 s / 30 pt 的判定交给 UIKit，没有按规格实现；第二下也没有 3 pt 死区 | `MapView.swift` 960–963、1095–1106 行 |
| 3 | 缩放的真实上下限没有学习：`writePinnedCamera`（学会 MapKit 实际夹住的距离并按实际距离重解）已写好但没被调用，`applyPickerCamera` 直接用 `PlannerMapCamera.pinnedCamera`。MapKit 夹住距离时中心按请求距离算，针会漂 | `MapView.swift` 251–271 行 vs 1110–1115 行 |
| 4 | 拖动/惯性中地址行没有「保持旧地址」：`onCameraMove` → `mapWillMove()` 把 `isPinMoving` 置真，`DestinationPickerView` 的针卡立刻整块换成「正在定位…」 | `PlannerModel.swift` 227–232 行、`DestinationPickerView.swift` 170–173 行 |
| 5 | 停稳后的地址时序不是规格的 0.3 s 取、0.15 s 淡入、超 1 s 转「正在获取地址」：实际是停稳后 0.7 s 再请求反查，等待期间显示「正在找这个位置…」，没有 0.15 s 淡入 | `PlannerModel.swift` 319 行、`DestinationPickerView.swift` 203–207 行 |
| 6 | 减弱动态只关了缩放/回正动画的时长，没关平移惯性和捏合/旋转收尾；规格要求所有动画与惯性直接到位 | `MapView.swift` 1182、1215 行 |

## 一，单指拖动

| 编号 | 验的是什么 | 当前实现状态 |
|---|---|---|
| 一.1 | 手指移动超过 3 pt 开始平移，前 3 pt 不位移，起手不跳 | **有差距。** 装的是系统 pan（`installPickerGestures`，955 行），阈值约 10 pt；`.began` 时用 `point - pan.translation` 回推抓取点，再把地图钉过去，一帧补上这段位移——正是规格不要的一次性跳动。`PickerPanRecognizer.startDistance = 3` 没接线。**也只能真机确认**修复后的手感。 |
| 一.2 | 地图跟手，针不动，针下地点随地图换 | **已实现。** 每个事件一次相机写入，只求解「让抓取的坐标落在当前手指下」的中心：`applyPickerCamera`、`PlannerMapCamera.pinnedCamera`。测试：`pinnedCameraPutsThePinOnTheAnchorOnAMapView`、`pinnedCenterPutsThePinUnderThePoint`。 |
| 一.3 | 松手有系统惯性；惯性全程与手指拖动共用同一套公式；停下不回弹、不吸附 | **已实现。** `startInertia` 每帧仍走 `applyPickerCamera` 同一个求解；`PlannerMapCamera.inertia` 用系统减速率。测试：`inertiaStepsKeepTheGrabbedCoordinateUnderTheFingerPoint`、`inertiaDecaysAndStopsWhenSlow`。**只能真机确认**最后一帧不回弹。 |
| 一.4 | 拖到屏幕边缘外继续跟手不跳；系统边缘手势不抢 | **只能真机确认。** 代码没有额外处理，交给 UIKit 和 `shouldReceive`。 |
| 一.5 | 全程不缩放、不旋转 | **已实现。** 平移分支只传 `distance: nil, heading: nil`；缩放旋转是另外的识别器。测试：`twoFingerPinchMovesNothingUntilPinchOrRotationBegins`。 |
| 一.6 | 拖动中和惯性中地址行保持旧地址，不变灰、不闪、不逐帧刷 | **有差距。** 相机一动 `mapWillMove()` 把 `isPinMoving` 置真，地址卡整块换成「正在定位…」。规格要的是保留旧地址。 |
| 一.7 | 停稳 0.3 秒后才取新地址，取回 0.15 秒淡入 | **部分实现。** 0.3 秒停稳有：`PlannerMapCamera.pickerIdleDelay`、`reportIdle`，测试 `idleLookupWaitsForTheGlideToSettle`。但反查本身又等 0.7 秒（`pinNameDelay`），没有 0.15 秒淡入（差距见摘要 5）。 |
| 一.8 | 取回超过 1 秒转「正在获取地址」并转圈；停稳前又动则丢弃旧结果 | **有差距。** 没有 1 秒转态；等待上限是 5 秒后按查不到名称处理（`pinNameTimeout`）。「旧结果不覆盖新位置」有：`pinMoveGeneration` 与 `isCurrent()`。 |

## 二，双指捏合和旋转

| 编号 | 验的是什么 | 当前实现状态 |
|---|---|---|
| 二.1 | 捏合与旋转同时识别，一次手势里可以又缩放又旋转，以针为中心 | **已实现。** 两个识别器同时活跃时模式为 `.twoFinger`，同一帧同时写距离和朝向（`updateTwoFinger`）。**只能真机确认**同时操作时是否跟着走。 |
| 二.2 | 捏合跟手、比例跟手、不加阻尼 | **已实现。** `PlannerMapCamera.pinchDistance(base:scale:)` 直接按比例。测试：`pinchScaleDividesCameraDistance`。 |
| 二.3 | 累计转动不到 8° 不旋转；过门槛从当时朝向起算，不补回前 8° | **已实现。** `rotationBeyondDeadZone`、`pickerHeading`、`updateTwoFinger` 的基线重定。测试：`rotationInsideTheDeadZoneTurnsNothing`、`rotationPastTheDeadZoneStartsFromItsEdge`、`rebasedRotationKeepsWhatWasAlreadyTurned`。 |
| 二.4 | 缩放到上下限时手指继续动、画面不动、不回弹不抖 | **有差距。** 自己的夹取范围是 50 m…1e9 m（`pickerDistanceRange`），不是 MapKit 的真实上限（随视图尺寸变）；真实上下限没有学习（摘要 3）。到真实上限时会按超出的距离求解中心，针会漂。**只能真机确认**漂移量。 |
| 二.5 | 全程不平移，两指中点移动地图中心也不跟 | **已实现。** 两指落下但没有捏合/旋转时模式是 `.idle`，不写相机。测试：`twoFingerPinchMovesNothingUntilPinchOrRotationBegins`。 |
| 二.6 | 松手后缩放和旋转各滑一小段，最长 0.4 秒、减速收尾、仍以针为中心；速度小直接停 | **已实现。** `startGlide`、`PlannerMapCamera.glide`、`glideTravel`，上限 `glideDuration = 0.4`。测试：`glideIgnoresSlowReleasesAndClampsFastOnes`、`glideTravelStopsAtTheEndAndSlowsDown`。**只能真机确认**手感与「抬手瞬间是否跳」。 |
| 二.7 | 点指北针，地图绕针转回正北，0.3 秒 easeInOut，针下地点不变 | **已实现。** `compassTap` → `startCompassTurn`，`turnToNorth` 走近路，每帧钉住针下坐标。测试：`turnToNorthTakesTheShortWay`。**只能真机确认**系统指北针的点击是否都进得来。 |

## 三，快速双击第二下拖着缩放

| 编号 | 验的是什么 | 当前实现状态 |
|---|---|---|
| 三.1 | 双击判定：第一下 ≤0.25 s 且移动 ≤10 pt；第二下 0.3 s 内按下、离第一下 ≤30 pt | **有差距。** 规格值写在 `PickerDoubleTapDragRecognizer` 里但没接线；实际用 `UILongPressGestureRecognizer(numberOfTapsRequired: 1, minimumPressDuration: 0)`，时间窗和距离窗是 UIKit 的，不是规格值。**只能真机确认**实际窗口。 |
| 三.2 | 第二下不抬手，上下移动超过 3 pt 才进入缩放，前 3 pt 不算、不跳 | **有差距。** 长按在第二下落指时就开始（`minimumPressDuration = 0`、`allowableMovement = .greatestFiniteMagnitude`），没有 3 pt 死区；`updateZoomDrag` 从落指位置算起，前 3 pt 已经缩放。 |
| 三.3 | 手指往上拖放大、往下拖缩小，左右移动不起作用 | **已实现。** `PlannerMapCamera.dragDistance(base:dragUp:)` 只用纵向偏移，`pow(2, -dragUp/120)`。测试：`dragDoublesAndHalvesPer120Points`。 |
| 三.4 | 每 120 pt 一倍，连续不分档 | **已实现。** `zoomDragPointsPerDoubling = 120`，测试同上。 |
| 三.5 | 以针为中心，针下地点不变 | **已实现。** `updateZoomDrag` 记下针下坐标，每帧 `pinnedCamera` 钉住；求解精度测试见 `pinnedCameraPutsThePinOnTheAnchorOnAMapView`。 |
| 三.6 | 抬手立即停，不做惯性 | **已实现。** 收尾惯性只对 `.pan` 和 `.twoFinger` 触发，`.zoomDrag` 抬起不启动 `pickerLink`。**只能真机确认**抬手一帧。 |
| 三.7 | 第二下按下后不拖直接抬起：什么都不做，地图不动 | **有差距。** 地图确实不动，但第二下落指即进入 `.zoomDrag`：`beginPickerSession` 会抬起大头针、并触发一次 `onCameraMove`（地址行切到「正在定位…」），抬起后还会做一次停稳取址。规格要的是「什么都不发生」。 |
| 三.8 | 第二下横向动得多时仍按纵向分量缩放，不进平移 | **已实现。** 模式解析里 `zoomDragActive` 优先于 `panActive`（`PickerGestureMode.resolve`），缩放只用 y。 |
| 三.9 | 单击不会因为等双击而变慢 | **已实现。** 单击什么都不做，没有为双击加的等待。 |

## 四，单击、双击不拖、双指轻点

| 编号 | 验的是什么 | 当前实现状态 |
|---|---|---|
| 四.1 | 单击地图什么都不发生 | **已实现。** 选点页没有单击识别器；地图自己的路线点击 `routeTap` 要求 `showsCenterPin == false`。**只能真机确认。** |
| 四.2 | 双击（第二下没拖）什么都不做，地图不动 | **有差距。** 见三.7：地图不动，但针会抬起一次、触发一次相机事件和一次停稳取址。 |
| 四.3 | 双指同时轻点（≤0.25 s、各移动 ≤10 pt）以针为中心缩小一倍，0.25 s easeOut | **已实现。** `PickerTwoFingerTapRecognizer`（另有落指间隔 0.15 s 的额外限制，规格只写「同时」）→ `pickerTwoFingerTapped` → `startPickerZoom(duration: 0.25)`，曲线 `easeOut`。测试：`easeOutStartsFastAndSettles`、`pinchScaleDividesCameraDistance(base: 1000, scale: 0.5)`。**只能真机确认**误触率。 |
| 四.4 | 三指及以上忽略，不做任何事 | **部分实现。** `PickerTwoFingerTapRecognizer` 第三指落下即失败；捏合/旋转只认两指。没有对三指平移做显式上限。**只能真机确认。** |

## 五，手指数量中途变化

| 编号 | 验的是什么 | 当前实现状态 |
|---|---|---|
| 五.1 | 单指拖动中加第二指：平移立刻结束、不给惯性；缩放旋转从这一帧起算，比例 1、角度 0，地图不跳 | **已实现。** 模式每次事件重算（`PickerGestureMode.resolve`），两指未开始捏合时是 `.idle`；第二指加入后 `updateTwoFinger` 重建基线（`pickerBaseDistance`、`pickerPinchReference`、`pickerRotationReference`），不按阈值补步。**只能真机确认**跳不跳。 |
| 五.2 | 两指中抬起一指：缩放旋转立刻结束、不给惯性；剩下一指接着平移，从这一帧起算 | **已实现。** 捏合识别器状态一结束模式就回到 `.pan`，`regrabsPan` 让平移重新抓取当前位置。测试：`liftingOneFingerMidZoomHandsOverToPanThatRegrabs`。**只能真机确认。** |
| 五.3 | 两指全抬起：按收尾惯性规则处理 | **已实现。** 只有 `numberOfTouches == 0` 时才 `startGlide`；剩一指走平移不给惯性。 |
| 五.4 | 三指或更多只认最先落下的两根，其余忽略 | **部分实现。** UIKit 识别器只跟踪前两指，但代码没有显式门禁。**只能真机确认。** |
| 五.5 | 手指落在按钮、指北针、面板上归控件，不进地图手势 | **已实现。** `shouldReceive` 把指北针上的触摸排除给指北针；按钮和面板是地图上的独立视图，不经过 picker 识别器。**只能真机确认。** |

## 六，地图在动时再碰它

| 编号 | 验的是什么 | 当前实现状态 |
|---|---|---|
| 六.1 | 惯性、缩放/旋转惯性、回中动画，手指一落立刻停在当前画面，不回弹、不继续 | **已实现。** `shouldReceive` 对 picker 识别器调用 `stopRecenter` 与 `interruptPickerMotion`；`stepTween`/`stepPickerLink` 被停掉后不再写相机。**只能真机确认**有没有一帧跳。 |
| 六.2 | 用来停住地图的那一下不算双击第一下 | **有差距。** 记录「这一下刚停住动画」的 `touchStoppedMotion` 只存在于未接线的 `PickerDoubleTapDragRecognizer`；现在长按识别器不区分，惯性中点一下停住、再点一下按住往上拖，仍可能被当成「轻点 + 按住」而直接进缩放。 |
| 六.3 | 停住后接着拖是新的单指平移，从当前画面起算 | **已实现。** 平移重新抓取当前位置（`regrabsPan`）。**只能真机确认。** |
| 六.4 | 旧动画的结束回调不许再改地图、也不许触发地址更新 | **已实现。** `recenterToken`、`cameraRevision`、`refreshGeneration` 式的令牌：`finishRecenter` 校验 token，`reportIdle` 校验 `cameraRevision`，`endTween` 清掉回调。 |

## 七，「回到原位」按钮和手势互相打断

| 编号 | 验的是什么 | 当前实现状态 |
|---|---|---|
| 七.1 | 回中动画进行中手指碰地图：手势赢，动画停在当前画面，按钮回到可点 | **已实现。** `stopRecenter` 只停不拉回；`recenterStage` 归 idle。**只能真机确认。** |
| 七.2 | 地图在惯性滑动时点回到原位：按钮赢，一次点击停惯性并开始回中 | **已实现。** `recenter` 先 `interruptPickerMotion` 再排回中。**只能真机确认。** |
| 七.3 | 手指正按着地图（拖或捏）时另一指点按钮：这次点击忽略，手势继续 | **有差距。** 没有「有手势进行中就忽略按钮」的判断；`recenter` 只挡 `recenterStage != .idle`。按下时点按钮会打断手势开始回中。 |
| 七.4 | 回中等位置（按钮转圈）时拖地图：取消这次回中，不回拉 | **已实现。** 同上 `stopRecenter`。**只能真机确认。** |
| 七.5 | 回中平移完成：地图停稳 0.3 秒后取新地址 | **已实现。** `finishRecenter` → `reportIdle`。地址时序本身的差距见一.6–一.8。 |

## 真机验收 1–11

按规格顺序，逐条给结论。每条先在代码里看有没有对应实现，再标真机项。

| # | 验的是什么 | 结论 |
|---|---|---|
| 1 | 单指慢拖左右上下各一次：比例尺和朝向不变；地址在停稳后才换 | **代码已实现比例尺/朝向不变**（平移只写中心）；**地址行为有差距**（拖动即换「正在定位…」，见一.6）。起手 3 pt 和地址观感**只能真机确认**。 |
| 2 | 单指快甩：有惯性；惯性中手指一碰就停，不再滑 | **代码已实现**（`startInertia` + `shouldReceive` 停 `pickerLink`）。**只能真机确认**碰停是否一帧内停住、抬手是否跳帧。 |
| 3 | 双指捏合大幅张开、合拢：针下地点不变，结束时偏移 ≤8 pt，单次 >15 pt 要查 | **求解层已实现并有 <0.5 pt 的 MKMapView 单测**（`pinnedCameraPutsThePinOnTheAnchorOnAMapView`）。**只能真机确认**手指实际偏移（手势中心、识别器延迟都会放大误差）。 |
| 4 | 双指旋转 90° 不抖、不偏向一边；先转 5° 看 8° 死区 | **死区与起算已实现并有单测**；**只能真机确认**抖不抖。 |
| 5 | 双指捏合中途抬一根：缩放立刻停，剩一根接着平移，不跳 | **代码已实现**（模式重算 + regrab，有单测）；**只能真机确认**不跳。 |
| 6 | 单指拖到一半加第二根：平移停，缩放接上，不跳 | **代码已实现**（`.idle` → 捏合重建基线）；**只能真机确认**不跳。 |
| 7 | 快速双击第二下拖：往上放大、往下缩小，针下地点不变 | **方向、比例、钉针已实现并有单测**；**时间窗、3 pt 起手有差距**。整体**只能真机确认**。 |
| 8 | 单击、长按、双击但不拖：都什么都不发生，针不动，地图不动 | **单击与长按已实现**（无单击识别器；长按需要先有一次轻点）；**双击不拖有差距**：针会抬起一次并触发相机事件/取址。**只能真机确认**可见程度。 |
| 9 | 惯性中滑点「回到原位」一次点击就开始回中；回中动画中碰地图停在当前画面 | **代码已实现**（`recenter` 先停惯性；`shouldReceive` 停回中）。**只能真机确认**。 |
| 10 | 甩一下等惯性自己停稳：针下地点就是最后那一帧算出的，不回到松手瞬间；等 0.3 秒看地址换成这一个 | **惯性逐帧钉针已实现并有单测**；**地址 0.3 秒后换这一条有差距**（实际停稳后 0.7 秒才请求反查，等待期间显示「正在找这个位置…」）。**只能真机确认**手感与地址行。 |
| 11 | 把针挪到路口，双指先缩到最小、再放到最大，回来看针下地点还是不是那一个 | **有差距。** 真实上下限没有学习（`writePinnedCamera` 未接线），到 MapKit 自己夹住的边界时中心按请求距离求解，针会漂。**必须真机确认**，且预计这一项现在过不了。 |

## 规格其余部分（顺带核对，未单列编号）

- **无障碍：旁白在针上上下滑，每次缩放一倍，以针为中心。** 已实现：`PickerPinView` 是 adjustable，`accessibilityIncrement/Decrement` → `adjustPicker(zoomIn:)`，针的读法「地图，针在…」在 `Coordinator.update` 里拼。
- **减弱动态：所有动画和惯性改为直接到位。** 部分实现：点按缩放与指北针回正会直接落位（`startPickerZoom`、`startCompassTurn` 判 `reduceMotion`）；**平移惯性、捏合/旋转收尾、回中动画仍在跑**（回中在 `recenter` 里按 `animated` 传入，已处理；惯性没处理）。

## 结论

- 本票的三条验收里，**「缩放到真实上下限时针下地点不变」目前不成立**（摘要 3 / 验收 11），原因是学习上下限的代码没接线，不是算法缺失。
- **「单指 3 pt 起手」和「双击第二下时间窗/距离窗」目前不成立**（摘要 1、2），原因同样是识别器写好没接线。
- 第一节、第三节、第四节、第六节里凡是涉及「手势中的地址行」「双击不拖什么都不会发生」的条目，与规格有可见差距（摘要 4、5 与三.7）。
- 其余条目代码已按规格实现，但多指识别器冲突、抬手跳帧、3 pt 起手、双击时间窗、上下限学习都必须真机确认，不能用模拟器或单测代替。
