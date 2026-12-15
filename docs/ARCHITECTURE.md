# 架构与刷机流程

本文说明 UpgradeTool-GUI 的分层架构、任务编排机制、三厂商（Rockchip / Allwinner / Qualcomm）的刷机流程，以及各流程涉及的协议命令与底层函数调用。协议常量与函数名以当前源码为准，源码位置见各节末尾。

## 1. 设计概览

- **三层主体**：QML 界面（`gui/qml/`）→ Qt/C++ 控制器（`gui/backend/`、`gui/`）→ 无 Qt 依赖的核心（`domain/`、`application/`、`backends/`、`platform/`）。
- **统一抽象**：所有厂商操作都建模为 `OperationRequest`（`Operation` + 厂商参数 + `Vendor`），由 `IDeviceBackend` 执行，返回 `OperationResult`，并通过 `IUpgradeObserver` 上报日志、进度和提示。
- **厂商隔离**：任务中的 step 必须属于同一厂商；设备以不可伪造的 `DeviceRef` 标识，执行前重新枚举并精确匹配，缺失或歧义直接失败，不按列表下标回退。
- **同步串行执行**：任务在 `EngineWorker` 所在线程中按 `TaskRunner` 顺序执行；批处理按“每个 step × 每个目标设备”串行，取消通过 `std::stop_source` 传播。
- **本地操作与设备操作分离**：固件解析、解包、生成 GPT、镜像转换、打包等本地操作不绑定设备，由独立的 `InspectionQueue` 线程执行；设备操作必须携带目标 `DeviceRef`。
- **可裁剪构建**：`UPGRADE_TOOL_GUI`、`UPGRADE_TOOL_ROCKCHIP`、`UPGRADE_TOOL_ALLWINNER`、`UPGRADE_TOOL_QUALCOMM`、`UPGRADE_TOOL_TESTS` 由 CMake 控制；关闭 GUI 时核心可在无 Qt 环境构建。

## 2. 总体架构

```mermaid
flowchart TB
    subgraph UI["表现层 QML"]
        QML["Main.qml / 页面 / 对话框 / 组件"]
    end

    subgraph CTRL["控制器与辅助层 gui/"]
        AC["AppController<br/>全局状态、任务启动、模式切换"]
        RC["RockchipController"]
        AWC["AllwinnerController"]
        QCC["QualcommController"]
        TC["TaskController<br/>进度/速率/取消"]
        DM["DeviceModel"]
        ADBR["AdbRunner / AdbService<br/>adb 进程与轮询"]
        EDLR["EdlRunner / EdlTransport<br/>ADB 或 DIAG 切换 EDL"]
        SWM["AllwinnerSwitchMonitor<br/>FEL/FES 端口监控"]
        INSP["InspectionQueue<br/>独立本地解析线程"]
        QTOBS["QtObserver<br/>IUpgradeObserver 适配"]
    end

    subgraph APP["应用编排层 application/"]
        EW["EngineWorker<br/>设备/任务工作线程"]
        TS["TaskService"]
        TR["TaskRunner"]
        BR["BackendRegistry"]
    end

    subgraph BK["后端层 backends/"]
        BF["BackendFactory"]
        RKB["RockchipBackend"]
        RKE["UpgradeEngine + legacy<br/>RKImage / RKBoot / AndroidDevice / RKComm"]
        AWB["AllwinnerBackend<br/>Firmware / Convert"]
        QCB["QualcommBackend<br/>qtq_execute 桥接"]
    end

    subgraph DOM["领域层 domain/"]
        OP["Operation / OperationRequest / TaskJob"]
        IF["IDeviceBackend / DeviceRef / IUpgradeObserver"]
        RES["OperationResult / FirmwareInfo / Message"]
    end

    subgraph PLAT["平台与第三方"]
        USB["platform::UsbContext + libusb<br/>Windows 原生驱动接口"]
        PROC["platform::Process<br/>adb 子进程"]
        LOG["LogService / FileLog"]
        LIB["libefex + qdl(嵌入式) + libxml2 + libzip + libusb"]
        OS["OS USB 栈 / udev / IOKit / WinUSB"]
    end

    QML --> AC
    QML --> RC
    QML --> AWC
    QML --> QCC
    QML --> TC
    QML --> DM
    RC --> AC
    AWC --> AC
    QCC --> AC
    AC --> DM
    AC --> ADBR
    AC --> EDLR
    AC --> TC
    ADBR --> SWM
    RC --> INSP
    AWC --> INSP
    QCC --> INSP
    INSP -->|"独立线程 inspectResult"| EW
    AC --> EW
    EW --> TS
    TS --> TR
    TS --> BR
    BR --> BF
    BF --> RKB
    BF --> AWB
    BF --> QCB
    RKB --> RKE
    RKB --> IF
    AWB --> IF
    QCB --> IF
    OP --> IF
    IF --> RES
    RKE --> IF
    AWB --> LIB
    QCB --> LIB
    RKB --> USB
    AWB --> USB
    QCB --> USB
    ADBR --> PROC
    EDLR --> PROC
    EW --> QTOBS
    QTOBS --> TC
    QTOBS --> LOG
    RKE --> LOG
    USB --> OS
```

### 2.1 模块职责

| 目录 | 职责 |
|---|---|
| `domain/` | 纯数据与接口：`Operation` 枚举与类型化请求参数、`IDeviceBackend`、`DeviceRef`、`IUpgradeObserver`、`OperationResult`、`FirmwareInfo`、`Message`（可翻译消息键与参数）。不依赖 Qt。 |
| `application/` | `TaskJob` 执行编排：`TaskService` 校验厂商一致性并预检设备，`TaskRunner` 按步骤/目标串行执行，`BackendRegistry` 分发到具体后端；`Inspection.h` 定义本地解析请求。 |
| `backends/rockchip/` | Rockchip 固件解析（`FirmwareService`）、升级引擎（`UpgradeEngine`）、协议实现（`legacy/` 下 rkdeveloptool 派生代码）、USB 传输（`LibusbTransport.cpp` / `WindowsRockusb.cpp`）、Maskrom 切换。 |
| `backends/allwinner/` | IMAGEWTY 固件解析与解包（`Firmware.cpp`）、离线镜像转换（`Convert.cpp`）、FEL/FES 传输与烧写流程（`AllwinnerBackend.cpp`、`Transport.cpp`）、平台 USB 线缆层（`LibusbWire.cpp` / `WindowsAllwinner.cpp`）。 |
| `backends/qualcomm/` | 内嵌 qdl 桥接（`qdl_bridge.c` 直接 `#include "qdl.c"`）、USB/QUD/节点传输、设备分类与操作策略（`DevicePolicy.h`、`OperationPolicy.h`）、`QualcommBackend`。 |
| `platform/` | 跨平台基础设施：路径与 UTF-8、文件与原子文件、进程启动（POSIX `posix_spawnp` / Windows `CreateProcessW`）、libusb context、USB 拓扑位置归一化、串口、日志与滚动文件。 |
| `gui/` | Qt/QML 控制器、设备与进度模型、ADB 与 EDL 模式切换、文件选择与配置、翻译与主题。`gui/backend/` 下为各厂商控制器与模型。 |
| `third_party/` | 静态编译的 `libusb`、`libefex`、`libzip`、`libxml2` 与 `qdl` 源码；`qdl` 由 `cmake/Qdl.cmake` 拷入构建目录并应用 `cmake/patches/qdl-embedded.patch`。 |
| `scripts/` | Linux udev 规则、Windows 驱动打包、macOS 图标与 DMG 打包、ADB 准备脚本等。 |

## 3. 任务编排与事件流

### 3.1 一次设备任务的调用时序

```mermaid
sequenceDiagram
    autonumber
    participant UI as QML 页面
    participant C as 厂商 Controller
    participant AC as AppController
    participant W as EngineWorker (QThread)
    participant TS as TaskService / TaskRunner
    participant BR as BackendRegistry
    participant B as IDeviceBackend
    participant O as QtObserver → TaskController / LogModel
    participant E as EdlRunner / AdbRunner / Monitor

    UI->>C: 点击执行或调用 Q_INVOKABLE
    C->>C: 组装 OperationRequest / TaskJob
    C-->>AC: executeRequested(job)
    AC->>AC: StartJob：校验可用性、构建 targets、加锁
    AC-->>W: requestExecute(job)（跨线程队列）
    W->>TS: Run(job, observer)
    TS->>BR: Validate(job)
    TS->>B: 预检：Scan() + MatchDevice(target)
    loop step 外层循环，target 内层循环（串行）
        TS->>B: Execute(request, DeviceRef, Cancellation, observer)
        B-->>O: OnOutput / OnMessage / OnStageMessage / OnProgress / OnResult
        B-->>TS: OperationResult
    end
    opt job.rebootAfter 且任务未失败/取消
        TS->>B: 追加 ResetDevice
    end
    TS-->>W: TaskSummary
    W-->>AC: taskFinished(summary)
    AC->>C: applyFinished / applyResult
```

### 3.2 任务与请求模型

- **`TaskJob`**：`steps`（同一厂商的多个 `OperationRequest`）、`targets`（`DeviceRef` 列表）、`continueOnError`（批处理失败后是否继续）、`rebootAfter`、`cancelled`（`shared_ptr<stop_source>`）、`logId`。
- **`OperationRequest`**：类型擦除的 `std::variant`，每个 `OperationPayload<Operation, Vendor, Parameters>` 固定操作与厂商，参数按业务语义命名（`RockchipParameters`、`AllwinnerOptions`、`QualcommOptions`），不传递命令行语法或参数位置。
- **本地/设备判定**：`IsLocalOperation()` 覆盖固件信息/解包/生成 GPT/镜像转换/打包摘要等；`IsSimulation()` 支持 Qualcomm 的 dry-run 与 VIP 摘要模式；`RequiresEnumeratedDevice()` 决定是否必须绑定设备并执行身份预检。
- **执行语义**（`application/TaskRunner.cpp`）：拒绝混用厂商或本地/设备步骤；对每个目标按步骤顺序执行，步骤失败默认终止整个 job（`continueOnError` 时仅标记该目标失败并继续其他目标）；取消时停止后续步骤并汇总状态。
- **周期扫描**：`AppController` 以 1 秒定时器触发 `EngineWorker::scanDevices()`，依次调用各后端 `Scan()` 并通过 `DeviceModel` 刷新列表；`InspectionQueue` 在独立线程运行 `InspectResult`，带 generation 编号丢弃过期结果。
- **记录与可观测性**：`LogService` 支持任务/步骤/设备上下文（`ScopedLogContext`）、`LogEntry` 请求翻译键，日志文件按 `FileLog` 大小限制滚动；`QtObserver` 将观察者回调转成 Qt 信号，驱动进度、日志和结果模型。

### 3.3 取消、错误与交互锁定

| 机制 | 实现 |
|---|---|
| 取消信号 | `Cancellation = std::shared_ptr<std::stop_source>`，从 `TaskJob` 传到后端；Rockchip `UpgradeEngine::SetCancellation` 用 `stop_callback` 映射到内部 `m_abort`，Allwinner 传输层把取消与截止时间映射为 libusb 异步传输取消，Qualcomm 通过 `cancelled` 回调反复检查。 |
| 交互锁定 | `AppController::interactionLocked()` 在任务执行、模式切换、驱动安装或退出过程中锁定界面操作；各厂商控制器还有 `setLocked` / `setActive` 状态，切厂商时只允许对应控制器的操作。 |
| 结果模型 | `OperationResult` 包含 `status`、`ErrorCode`、`kind`、`items`（展示行）、`firmware`、`partitions`、`bytes` 等；失败诊断写入 `diagnostic` / `diagnosticMessage` 并进入日志。 |
| 设备失效 | 任务开始前与后端 `Execute` 内再次 `Scan` 并按 `DeviceIdentity` 匹配；`-2` 表示歧义，缺失或歧义分别返回 `DeviceMissing` / `DeviceAmbiguous`，不会退化为其他端口。 |

## 4. 设备发现、身份与模式切换

### 4.1 设备识别

| 厂商 | USB ID / 接口 | 模式识别 | 后端扫描实现 |
|---|---|---|---|
| Rockchip | VID `2207`，接口类 `0xff/0x06/0x05` | `RKUSB_MASKROM=0x01`、`RKUSB_LOADER=0x02` | `CRKScan(30,20)` 枚举并 `ProbeRockusb`；身份使用 `uiLocationID`（USB 拓扑）+ 序列号 |
| Allwinner | `1f3a:efe8`，厂商自定义批量接口 | FEL（mode 1）、FES（mode 2） | `AllwinnerBackend::Scan` 基于 libusb 枚举，身份使用 bus + port 链路；连接时 `sunxi_efex_init` 读取模式/芯片 ID |
| Qualcomm | VID `05c6`；下载态 `9008`（EDL）/`900e`（Crash-dump），接口类 `ff/ff/ff|10|11|13` | `QTQ_EDL`、`QTQ_DUMP`、`QTQ_DIAG`、`QTQ_ADB` | `qtq_scan` 合并 `qtq_discover_usb`（libusb 只读描述符）与 Windows `qud_list`（QDLoader COM）；身份绑定 transport、instance/path、bus/ports、interface/endpoint |

`DeviceRef` 由 `DeviceAccess::Reference(DeviceIdentity)` 生成不可变键与 `IdentityToken`，`MatchDevice` 按规则比对，展示层只能传递 `DeviceRef`，不能自造目标。`DeviceIdentity` 规则在 `backends/DeviceIdentity.h`。

### 4.2 模式切换流程

```mermaid
flowchart TD
    A["ADB 设备已授权"] -->|Rockchip 点击 Switch| R1["adb devices -l 解析 usb:bus-ports"]
    R1 --> R2["映射序列号到物理 USB 端口"]
    R2 --> R3["adb -s serial reboot loader"]
    R3 --> R4["同 USB 拓扑位置轮询 Loader 重新枚举（10s）"]

    A -->|Allwinner 点击 Switch| F1["adb -s serial shell 运行 kProbe 探测系统"]
    F1 --> F2{"是否为 Android / Buildroot / T3?"}
    F2 -->|Android| F3["adb -s serial reboot efex"]
    F2 -->|Buildroot 且 T3 + root + devmem| F4["shell: devmem 0x01c20508 32 0x5AA5A55A 校验后 sync; reboot"]
    F2 -->|Buildroot 非 BusyBox| F5["shell: reboot efex"]
    F3 --> F6["AllwinnerSwitchMonitor 按目标 USB 端口轮询并握手 FEL/FES"]
    F4 --> F6
    F5 --> F6

    A -->|Qualcomm Switch to EDL| Q1{"切换方式"}
    Q1 -->|ADB| Q2["adb -s serial reboot edl"]
    Q1 -->|DIAG 串口或 USB| Q3["打开 DIAG 会话；0x7e 分帧 + CRC16(0x8408)"]
    Q3 --> Q4["发送 0x00 查询 DIAG_VERNO_F（55 字节版本响应）"]
    Q4 --> Q5["发送 4B 65 01 00 请求进入 EDL"]
    Q2 --> Q6["同 USB 位置等待 05c6:9008 出现（默认 45s）"]
    Q5 --> Q6
```

**Rockchip Loader → Maskrom**（`backends/rockchip/MaskromTransition.h`）：

1. 仅 Loader 模式允许切换；发送 `RKU_ResetDevice(RST_RESETMASKROM_SUBCODE=3)`，即 CBW 操作码 `DEVICE_RESET (0xFF)`。
2. 每 50ms 扫描同一 `uiLocationID`；必须该位置恰好出现一个 `RKUSB_MASKROM` 才成功，超时（`CRKScan` 超时 30s）、歧义或取消分别返回明确结果。
3. 该流程只接受精确 USB 位置，避免同机插入的其他 Maskrom 设备误判。

**Allwinner ADB → FEL 细节**（`gui/AdbRunner.cpp`、`gui/AllwinnerSwitchMonitor.cpp`）：

- `kProbe` 脚本通过 `adb -s <serial> shell` 读取 Android 版本、Buildroot 标记、`/proc/device-tree/compatible`、UID、是否存在 `devmem` 和 `reboot`。
- 标准入口优先 `adb -s <serial> reboot efex`；BusyBox 的 `reboot` 会忽略 `efex` 参数，因此 T3 Buildroot（`sun8iw11p1`、root、`devmem`）自动改用 `devmem 0x01c20508 32 0x5AA5A55A` 校验后 `sync && reboot`；也可在界面上强制选择 T3 方式。
- 发送切换命令前先启动 `AllwinnerSwitchMonitor`：按 `bus + ports` 锁定目标端口，发现新的 `1f3a:efe8` 后调用 `AllwinnerBackend::Connect()` 完成 `sunxi_efex_init` 握手并保留会话，避免绕过 FEL 启动条件。

**Qualcomm → EDL 细节**（`gui/EdlRunner.cpp`、`gui/EdlTransport.cpp`）：

- ADB 方式要求已授权设备，执行 `adb -s <serial> reboot edl`。
- DIAG 方式支持串口（COM/设备节点）或 USB 自定义接口；帧格式为 `0x7e` 结束标记、`0x7d` 转义（字节异或 `0x20`）、`CRC16`（初值 `0xffff`、多项式 `0x8408`、结果取反）尾部校验。发送 `0x00` 读取版本响应（要求长度 ≥ 55 且首字节为 0），再发送 `4b 65 01 00`（EDL 请求）并验证响应前缀。
- 发出请求后在同 USB 拓扑位置等待 `9008` 下载接口出现并完成访问检查；Crash-dump `900e` 只允许 RAM dump，不允许普通刷写。
- Windows 上还支持 `QUD`（QDLoader COM）传输；Linux/macOS 归一化时会丢弃 QUD 选择，只使用 USB。

## 5. Rockchip 后端

### 5.1 关键文件与职责

- `backends/rockchip/FirmwareService.cpp`：固件信息解析与目录解析（`InspectDirectory` 解析 `parameter.txt` 和同目录 `.img`/loader 文件）。
- `backends/rockchip/legacy/RKImage.cpp`、`RKBoot.cpp`、`RKAFEntry.h`、`Parameter.cpp`：RKFW/RKAF 容器、Boot 表、参数文件与 GPT 生成。
- `backends/rockchip/legacy/AndroidDevice.cpp`：IDB 构造、Firmware 包流式写入、sparse 处理、分区/参数/GPT 写入。
- `backends/rockchip/legacy/Upgrade.cpp`：步骤表与 `CRKUpgrade::Run()` 状态机。
- `backends/rockchip/legacy/RKComm.cpp`、`RKDevice.cpp`：CBW/CSW 命令封装、设备级操作。
- `backends/rockchip/UpgradeOperations.cpp`、`StorageOperations.cpp`、`PartitionOperations.cpp`、`DeviceOperations.cpp`：`UpgradeEngine` 的操作实现与分发。
- `backends/rockchip/LibusbTransport.cpp` / `WindowsRockusb.cpp`：跨平台 USB 传输抽象 `UsbTransport`（Bulk / Control / Reset / Serial）。

### 5.2 固件容器与解析

- **RKFW update.img**：头部 `RKFW`（`0x57464B52`），包含 Boot 区（Loader 镜像，`CRKBoot` 解析 `471/472/FlashHead/FlashData/FlashBoot`）和 RKAF 固件区；RKAF 表入口 `0x70` 字节，记录分区名、文件名、偏移、大小、目标 LBA 等。`CRKAndroidDevice::LoadFirmwarePackage` 读取 RKAF 表，数据不落盘、按偏移流式读取。
- **独立 Boot/Loader 文件**：`BOOT` / `LDR ` 魔数，可由 `CRKImage::ObjectInit` 按 `.bin` 处理，用于 `LoaderUpgrade` / `DownloadBoot` / `EraseFlash`。
- **SSFW 多存储固件**（`0x57465353`）：`CRKImage::OpenStorageFirmware` 解析多存储条目；`FirmwareService::Inspect` 支持查看条目和按 `entryIndex` 查看内嵌 RKFW；`FirmwareExtract` 通过 `ExtractStorageFw` 解包。整包升级 `FirmwareUpgrade` 基于 `CRKImage::ObjectInit` + `LoadFirmwarePackage`，仅接受 RKFW 更新包。
- **parameter / GPT**：`Parameter.cpp` 解析 `parameter.txt` 中的 `CMDLINE`、分区名/偏移/大小以及 `TYPE: GPT`；`CreateGptByParameter` 在本地生成主/备 GPT，`WriteParameter` / `WriteGpt` 分别写入设备的 parameter 区或 GPT 主备表。
- **Sparse 镜像**：识别 Android sparse 头 `0xed26ff3a`，按 `CHUNK_TYPE_RAW`、`FILL`、`DONT_CARE`、`CRC32` 解包并分块写入；UBI/JFFS 镜像在整包写入时直接报不支持。

### 5.3 整包固件升级流程

```mermaid
sequenceDiagram
    autonumber
    participant U as FirmwarePage
    participant E as RockchipController
    participant EN as UpgradeEngine
    participant IMG as CRKImage / RKBoot / RKAF
    participant UP as CRKUpgrade
    participant DEV as CRKAndroidDevice
    participant USB as CRKUsbComm (CBW/CSW, Vendor Request)
    participant D as Rockchip 设备

    U->>E: 选择 update.img
    E->>EN: FirmwareInfo（InspectionQueue 本地解析）
    EN->>IMG: FirmwareService::Inspect
    IMG-->>U: 芯片、版本、Loader、构建时间、签名、分区表

    U->>E: executeFirmwareUpgrade(reboot)
    E->>EN: TaskJob[FirmwareUpgrade]
    EN->>EN: ResolveDevice（按 location + serial 匹配）
    EN->>IMG: CRKImage::ObjectInit + CRKBoot 解析
    EN->>DEV: LoadFirmwarePackage（读取 RKAF 表）
    EN->>UP: CRKUpgrade(CreateUpgradeStep, WORKFLOW_UPGRADE)
    loop 按步骤表执行，按当前 USB 模式掩码过滤
        alt 需要从 Maskrom 启动 Loader
            DEV->>USB: RKU_DeviceRequest(0x0471/0x0472, payload)
            USB->>D: Vendor Control OUT（bRequest=0x0C, wIndex=0x0471/0x0472，CRC16 追加）
            DEV->>EN: 等待设备重新枚举为 Maskrom/Loader
        end
        DEV->>USB: RKU_TestDeviceReady / RKU_ReadCapability / CheckChip / RKU_ReadFlashInfo
        DEV->>DEV: PrepareIDB：构造 IDB 扇区（FlashHead/FlashData/FlashBoot）
        DEV->>USB: RKU_WriteLBA(64, 扇区数, IDB)
        DEV->>USB: RKU_ResetDevice（必要时）并等待 Loader 重新枚举
        DEV->>USB: 写入 parameter（LBA 0x2000）或 GPT（LBA 0 与末尾备份）
        DEV->>USB: 逐分区写入：sparse 先 RKU_EraseLBA 再 RKU_WriteLBA；普通镜像直接分块 RKU_WriteLBA
        DEV->>USB: RKU_ResetDevice（任务启用重启时）
    end
    EN-->>E: OperationResult + OnProgress/OnUpgradePrompt/日志
```

`CRKUpgrade` 的升级步骤表（`Upgrade.cpp:s_upgradeStep`）核心顺序为：

`DOWNLOAD_BOOT → WAIT_MASKROM → TEST_DEVICE → GET_NEW_DISK_SIZE → CHECK_CHIP → GET_FLASH_INFO → PREPARE_IDB → DOWNLOAD_IDB（条件步骤）→ RESET_DEVICE → WAIT_LOADER → TEST_DEVICE → DOWNLOAD_IMAGE → RESET_DEVICE`。

每步带 `uiMask`，与设备当前 `emUsbType` 按位匹配：例如 `0x01` 只在 Maskrom 执行、`0x02` 只在 Loader 执行、`0x03` 两者都执行。因此同一个步骤表可以在 Maskrom 直接刷写或 Loader 二次升级两种起始状态间复用；`bConditional/bSkipCount` 处理 IDB 已存在或无需下载的分支。`Regenerate` 类工作流（`CreateDownloadIDBStep`、`CreateEraseAllBlocksStep`、`CreateRestoreStep`）使用同一引擎。

### 5.4 原始镜像 / 分区烧录流程

```mermaid
flowchart TD
    A["Raw Image Flash 页面"] --> B["选择拆分包目录 / parameter.txt，或手动添加行"]
    B --> C["InspectionQueue: FirmwareService::InspectDirectory 解析 parameter.txt + .img / loader"]
    C --> D["RockchipController 生成有序 TaskJob"]
    D --> E{"行类型"}
    E -->|"Loader"| F["LoaderUpgrade：CreateDownloadIDBStep 更新 IDB"]
    E -->|"parameter"| G["DownloadImage：parameter → WriteParameter 或 WriteGpt"]
    E -->|"分区镜像"| H{"forceByAddress?"}
    H -->|是| I["DownloadImage：按输入扇区地址直接写"]
    H -->|否| J["DownloadPartition：读设备 GPT/parameter 查 LBA → DownloadImage"]
    F --> K["job.rebootAfter → 任务末尾 ResetDevice"]
    G --> K
    I --> K
    J --> K
```

分区查找与写入细节：

- `DownloadPartition` 对 `parameter` 行按文本是否含 `TYPE: GPT` 选择 `WriteGpt` 或 `WriteParameter`；普通分区先 `GetPartitionLba`：`ReadGpt`（`RKU_ReadLBA(0,34)`）或 `ReadParam`（`RKU_ReadLBA(0x2000,512)`）解析分区起点/大小，再 `DownloadImage`。
- `WriteSparseLba` 按 `uiSize` 逐段 `RKU_EraseLBA`，再按 sparse chunk 写入；普通 `WriteLba` 以 `DEFAULT_RW_LBA` 或设备能力带宽分块调用 `RKU_WriteLBA`，单次扇区数受 `0xFFFF` 限制。
- 工具支持按设备能力动态协商传输带宽：`RKU_TestDeviceReady` 返回的 `dwCurrent` 用于计算 `WriteLBACore` 的块大小（`m_uiBand << 14`，上限 `0xFFFF * 512`）。

### 5.5 底层协议命令（RockUSB）

Rockchip USB 通信由 `CRKUsbComm`（`RKComm.cpp`）实现，使用 **CBW/CSW 包装的 Bulk 协议**：

- CBW 结构：`dwCBWSignature = "USBC" (0x43425355)`、随机 tag、传输长度、方向、LUN、CBWCB 命令块；设备返回 CSW：`dwCSWSignature = "USBS" (0x53425355)`、匹配 tag、残留长度、状态。
- 命令操作码（`USB_OPERATION_CODE`，`RKComm.h`）：

| 操作码 | 值 | 用途 / 典型调用 |
|---|---|---|
| `TEST_UNIT_READY` | `0x00` | 设备就绪/进度查询（`RKU_TestDeviceReady`） |
| `READ_FLASH_ID` | `0x01` | 读 Flash ID（`RKU_ReadFlashID`） |
| `TEST_BAD_BLOCK` | `0x03` | 坏块检测 |
| `READ_SECTOR` / `WRITE_SECTOR` | `0x04` / `0x05` | 带 spare 的页读写（`RKU_ReadSector` / `RKU_WriteSector`） |
| `ERASE_NORMAL` / `ERASE_FORCE` | `0x06` / `0x0B` | 块擦除（`RKU_EraseBlock`） |
| `READ_LBA` / `WRITE_LBA` | `0x14` / `0x15` | 扇区读写（`RKU_ReadLBA` / `RKU_WriteLBA`） |
| `ERASE_SYSTEMDISK` | `0x16` | 系统盘擦除 |
| `READ_SDRAM` / `WRITE_SDRAM` / `EXECUTE_SDRAM` | `0x17` / `0x18` / `0x19` | SRAM/SDRAM 读写与执行（`RKU_WriteSDRam` / `RKU_RunSDRam`） |
| `READ_FLASH_INFO` | `0x1A` | 读 Flash 容量/页/块/ECC（`RKU_ReadFlashInfo`） |
| `READ_CHIP_INFO` | `0x1B` | 读芯片信息（`RKU_ReadChipInfo`） |
| `SET_RESET_FLAG` | `0x1E` | 设置复位标记 |
| `READ_COM_DATA` | `0x28` | 读取串口日志数据（`RKU_ReadComData`） |
| `CHANGE_STORAGE` / `READ_STORAGE` | `0x2A` / `0x2B` | 存储切换/列表（`RKU_SwitchStorage` / `RKU_ReadStorageList`） |
| `READ_OTP_CHIP` | `0x2C` | 读 OTP |
| `READ_CAPABILITY` | `0xAA` | 读能力位（direct-LBA、新 IDB 等） |
| `DEVICE_RESET` | `0xFF` | 复位设备（`RKU_ResetDevice`，subcode 0~4） |

- **Maskrom Vendor Request**：`RKU_DeviceRequest(dwRequest=0x0471/0x0472, payload)` 通过控制传输 `bmRequestType=0x40`、`bRequest=0x0C`、`wIndex=dwRequest` 发送最多 4096 字节分片，并在末尾附加 CCITT CRC16；用于上传 Boot 区 `471/472` 条目并启动 miniloader（仅 Maskrom 模式支持）。
- **复位 subcode**：`RST_NONE=0`、`RST_RESETMSC=1`、`RST_POWEROFF=2`、`RST_RESETMASKROM=3`、`RST_DISCONNECTRESET=4`；`EnterMaskrom` 使用 subcode 3。
- **IDB**：`PrepareIDB` 组织扇区 0..3（含 BCD 时间、ChipInfo、RC4 加密等）及 `FlashData` / `FlashBoot`，`DownloadIDBlock` 最终调用 `RKU_WriteLBA(64, ...)` 写入 loader 区。
- **进度与提示**：设备层通过 `ProgressThunk` / `PromptThunk` 静态回调转发到 `IUpgradeObserver::OnProgress` / `OnUpgradePrompt`，`UpgradeEngine` 负责百分比去重和日志捕获。

## 6. Allwinner 后端

### 6.1 关键文件与固件格式

- `backends/allwinner/Firmware.cpp/.h`：IMAGEWTY v1/v2/v3 容器解析、MBR、`SYS_CONFIG` 分区表、sparse 布局、解包与检查。
- `backends/allwinner/AllwinnerBackend.cpp`：连接会话管理、FEL→FES 准备、固件/原始镜像烧写主流程、设备信息与重启。
- `backends/allwinner/Transport.cpp`、`LibusbWire.cpp` / `WindowsAllwinner.cpp`：`ITransport` 协议封装与 libusb 异步批量传输。
- `backends/allwinner/Convert.cpp`：离线 programmer/整包镜像转换（SPI NOR / SD / eMMC / SD NAND / UFS）。
- `third_party/libefex`：eFEX/FEL/FES 协议实现，导出 `sunxi_efex_*` API。

固件与数据格式：

- **IMAGEWTY**：头部 1024 字节，版本 `0x100/0x200/0x300`，随后依次是条目头；每个条目有主类型、子类型、文件名、偏移和存储/展开大小。条目通过子类型（如 `FES_1-0000000000`、`UBOOT_0000000000`、`1234567890___MBR`、`1234567890PREB_0`、`BOOTPKG-00000000` 等）定位。加密固件直接拒绝。
- **MBR**：`1234567890___MBR`，16KB 扇区，偏移 8 为 `"softw411"`，Crc32 校验；分区表位于偏移 32，每项 128 字节（起始地址、扇区数、名称、只读标志）。
- **SYS_CONFIG**：`SYS_CONFIG000000` 为 INI 文本，`[partition]` 段的 `name`、`downloadfile`、`size` 字段映射到 MBR 分区。
- **Boot 组件选择**：按设备安全模式 `secure`（0/1/4）与存储类型选择 TOC/UBOOT/BOOTPKG 及 boot0 对应子类型（NAND/SDCARD/SPINOR/UFS 等）；启动前先完整读取 boot0/boot1/preboot 并校验大小，避免擦除后才发现固件不完整。

### 6.2 固件与原始镜像烧写时序

```mermaid
sequenceDiagram
    autonumber
    participant U as Allwinner 页面
    participant E as AllwinnerController
    participant B as AllwinnerBackend / Flash
    participant FW as Firmware (IMAGEWTY)
    participant T as ITransport (libefex)
    participant D as Allwinner 设备 (FEL/FES)

    U->>E: 选择固件、模式与分区
    E->>B: AllwinnerInspect（InspectionQueue 本地解析）
    B->>FW: 解析 IMAGEWTY、MBR、SYS_CONFIG
    U->>E: 点击执行
    E->>B: TaskJob[AllwinnerFlash / AllwinnerRaw]
    B->>FW: 预校验下载列表、容量、sparse、启动组件、逻辑偏移
    B->>T: Acquire() → Open(target)；sunxi_efex_init
    T->>D: 读取设备响应（mode 1=FEL 或 2=FES）

    opt mode == 1 (FEL)
        B->>T: FelWrite(ret,136 bytes) / FelWrite(run,FES_1) / FelExec(run)
        T->>D: 初始化 DRAM，轮询返回状态
        B->>T: 上传 DTB、SYS_CONFIG、BOARD_CONFIG、UBOOT 并 FelExec
        T->>D: 等待同 USB 端口重新枚举为 FES（45s）
    end

    B->>T: QueryStorage / QuerySecure / QuerySize
    alt 非 Partition 模式（FullErase / PartitionErase / KeepData 中的擦除标记）
        B->>T: fes_down(tag=0x7f04, erase flag) + verify_status
    end
    opt 存在 EXT4/UBIFS 镜像且存储非 eMMC
        B->>T: fes_down(tag=0x7ff0, 4096 字节)
    end
    B->>T: fes_down(tag=0x7f01, MBR) + verify_status(0x7f01)
    B->>T: FlashAccess(true)：fes_flash_set_onoff(1)
    loop 每个选中分区（1 MiB 分块；sparse 支持 RAW/FILL/DONT_CARE）
        B->>T: fes_down(tag=0x8000, addr=sector, data)
        opt verify == true
            B->>T: fes_verify_value(addr, size) 校验 checksum 与 0x6a617603
        end
    end
    B->>T: FlashAccess(false)
    B->>T: 写 Preboot(0x7f08) / Boot1(0x7f02) / Boot0(0x7f03) + verify_status
    B->>T: Finish() → fes_tool_mode(NORMAL, REBOOT 或 POWEROFF)
```

烧写模式语义（`AllwinnerBackend.cpp`）：

| 模式 | 行为 | 默认 |
|---|---|---|
| `Partition` | 只写所选分区，不写擦除标记；不勾选分区时拒绝执行 | |
| `KeepData` | 跳过 `udisk`、`private`、`reserve` 分区，保留用户数据 | |
| `PartitionErase` | 写擦除标记 `0x01` | |
| `FullErase` | 写擦除标记 `0x12` | 固件烧录默认 |

- 固件烧录默认 `FullErase`、`verify=true`，完成后默认重启（`PostAction::Reboot`，还支持 `PowerOff` / `Shutdown`）；`verify` 逐块计算 32 位小端 word 累加和，并与 `sunxi_efex_fes_verify_value` 返回的 `media_crc` 及 `flag=0x6a617603` 比较。
- 原始镜像烧录固定全擦、不校验、完成后重启；`RawMode::LogicOffset` 时地址设为 `0x100000000 - offset`，默认逻辑偏移 SD/eMMC 为 `40960` 扇区、SPI NOR 为 `2106` 扇区（可由界面覆盖），`RawMode::Command` 地址为 0；逻辑偏移模式还会构造 `RawMbr` 匹配 copies 数量。
- 校验、状态检查均先于或随写入执行；擦除/写入阶段异常也会尝试 `FlashAccess(false)` 关闭访问，避免设备保持在存储访问状态。
- 离线 `AllwinnerConvert` 无需设备：解析 DTB 的 `logic_offset` / `nor_map`（`UBOOT` 内嵌 DTB 回退），拷贝并展开 sparse 分区、重写 GPT 主备头、生成 programmer 或 NOR 整包镜像。

### 6.3 底层协议与调用

`Transport.cpp` 将 `ITransport` 映射为 `libefex` 调用（通过 `UsbWire` 提供 `sunxi_usb_bulk_send/recv` 回调）：

| 逻辑操作 | libefex / 协议 |
|---|---|
| 打开与握手 | `sunxi_efex_init(&ctx)`，填充端点 `epin/epout` 与 `sunxi_usb_bulk_recv/send` 回调；响应给出 mode（1=FEL、2=FES）、chip、firmware |
| FEL 传输 | `sunxi_efex_fel_write` / `sunxi_efex_fel_read` / `sunxi_efex_fel_exec`，用于 DRAM 初始化与 U-Boot 加载执行 |
| 设备查询 | `sunxi_efex_fes_query_storage`、`sunxi_efex_fes_query_secure`、`sunxi_efex_fes_probe_flash_size` |
| FES 下载 | `sunxi_efex_fes_down(ctx, buf, len, addr, tag)`，按 tag 写入存储或参数区；大块每 1 MiB 分片 |
| 校验 | `sunxi_efex_fes_verify_value` / `sunxi_efex_fes_verify_status`（`sunxi_fes_verify_resp_t.flag` 成功值为 `0x6a617603`） |
| 存储访问开关 | `sunxi_efex_fes_flash_set_onoff(ctx, &type, on)` |
| 结束动作 | `sunxi_efex_fes_tool_mode(ctx, TOOL_MODE_NORMAL, REBOOT/POWEROFF)` |

FES 数据标签（`third_party/libefex/includes/efex-fes.h`）：

| Tag | 名称 | 用途 |
|---|---|---|
| `0x7f00` | `SUNXI_EFEX_DRAM_TAG` | DRAM 配置 |
| `0x7f01` | `SUNXI_EFEX_MBR_TAG` | 分区表 |
| `0x7f02` / `0x7f03` | `BOOT1_TAG` / `BOOT0_TAG` | 启动分区镜像 |
| `0x7f04` | `SUNXI_EFEX_ERASE_TAG` | 擦除模式标记（`0x12` 全擦、`0x01` 分区擦除、`0x00` 保留数据） |
| `0x7f08` | `SUNXI_EFEX_PREBOOT_TAG` | Preboot 镜像 |
| `0x7ff0` | `SUNXI_EFEX_EXT4_UBIFS_TAG` | EXT4/UBIFS 预擦除标记 |
| `0x8000` | `SUNXI_EFEX_FLASH_TAG` | 分区数据写入（地址为扇区号） |

`LibusbWire.cpp` 通过 `libusb_fill_bulk_transfer` + `libusb_submit_transfer` 异步提交传输，主循环用 `libusb_handle_events_timeout` 驱动，并按 `cancelled` / `deadline` 调用 `libusb_cancel_transfer`；打开时按 bus + ports 精确匹配目标设备并 `libusb_claim_interface`（必要时 detach 内核驱动）。

## 7. Qualcomm 后端

### 7.1 内嵌 qdl 架构

- CMake 在配置期把 `third_party/qdl/src` 与 `include` 复制到 `build/qdl-embedded`，应用 `cmake/patches/qdl-embedded.patch` 去掉 CLI 入口、加入回调/取消/QUD 适配/独立 libusb context；随后把 `qdl.c` 直接 `#include` 进 `backends/qualcomm/qdl_bridge.c`，以静态库 `qdl_embedded` 链接，不需要外部 `qdl` 可执行文件。
- `qdl_bridge.c` 提供稳定的 C ABI：`qtq_scan`、`qtq_execute`、`qtq_defaults` 等；内部调用 qdl 的 `qdl_open`、`qdl_ensure_configured`、`qdl_determine_bootable`、`qdl_cmd_reset`、`sahara_run`、`sahara_chipinfo`、`sahara_device_reset`、`firehose_run`、`firehose_reset`、`firehose_provision`、`zipper_write`、`sahara_archive_write` 等，并通过 `qtq_callbacks` 回传日志、进度、结果项和错误。
- 每条操作都经过 `DevicePolicy` / `OperationPolicy` 分类与许可检查：下载模式 VID `05c6`、PID `9008`（EDL）或 `900e`（Crash-dump）；只有 `QTQ_EDL` 允许刷写、分区工具等，`QTQ_DUMP` 只允许 RAM dump；接口必须为 class `0xff`、subclass `0xff`、protocol `ff/10/11/13` 且具有 IN/OUT 端点。
- 支持三种传输/入口：USB（libusb）、QUD（Windows QDLoader COM 端口）、串口节点（仅 `QualcommKickstart` 且指定 `node` 时，POSIX 使用非阻塞 `poll` 读写）。`Dry run` / VIP 摘要使用 `QDL_DEVICE_SIM` 模拟设备，不访问硬件。

### 7.2 刷机时序（XML + Firehose）

```mermaid
sequenceDiagram
    autonumber
    participant U as Qualcomm 页面
    participant E as QualcommController
    participant B as QualcommBackend
    participant Q as qdl_bridge (qtq_execute)
    participant QDL as qdl core (sahara / firehose)
    participant T as 传输层 (USB / QUD / node)
    participant D as Qualcomm 设备

    U->>E: 选择 programmer + rawprogram/patch XML（或 raw 操作）
    E->>E: 校验 XML 结构、选项互斥与数值范围
    E->>B: OperationRequest(QualcommFlash / QualcommRaw / ...)
    B->>B: Scan + MatchDevice + EligibilityReason；填充 target 身份
    B->>Q: qtq_execute(request, callbacks)
    Q->>QDL: load_images（programmer 或 Sahara 镜像映射）
    Q->>QDL: load_ops（libxml2 解析 program / patch / read / ufs XML）
    Q->>QDL: qdl_ensure_configured（configure + storage）
    Q->>QDL: qdl_determine_bootable（setbootablestoragedrive）
    Q->>QDL: qdl_cmd_reset（除非 skipReset）
    Q->>T: qdl_open（按 serial/target 绑定；模拟时 QDL_DEVICE_SIM）
    Q->>QDL: sahara_run(images)
    QDL->>D: Sahara HELLO / HELLO_RESP → READ_DATA / READ_DATA64 → 数据 → END_OF_IMAGE → DONE
    D-->>QDL: 接收 programmer，进入 Firehose
    QDL->>T: firehose_run(ops)
    T->>D: configure（MemoryName、MaxPayloadSizeToTargetInBytes、Verbose、ZlpAwareHost）
    loop 按 XML 顺序处理 ops
        T->>D: program / erase / read / patch / getsha256digest
        D-->>T: response（ACK/NAK）+ 可选数据流
    end
    T->>D: power reset（Firehose reset）
    Q-->>B: log / progress / item 回调
    B-->>E: OperationResult
```

### 7.3 Qualcomm 操作与底层映射

| 应用操作 | `qtq_command` / 内部路径 | Firehose / Sahara 行为 |
|---|---|---|
| 固件烧录（Flat Build / Meta / 打包） | `QTQ_FLASH` 或 `QTQ_PACKAGE` | `qdl_cmd_flash` / `contents_load` 或 `flashmap_load`，解析 XML / flashmap，生成 Firehose 操作列表；执行前经 `ensure_configured`、`determine_bootable`、`reset` |
| 分区工具（raw） | `QTQ_RAW` | `QualcommRawOperation` 映射：`Read` → `read_cmd_add`，`Write` → `program_cmd_add`，`Erase` → `erase_cmd_add`，`Sha256` → `sha256_cmd_add`，`Reset` → `qdl_cmd_reset`（必须是最后一步） |
| 芯片信息 | `QTQ_CHIPINFO` | `sahara_chipinfo`（Sahara EXECUTE 命令读取序列号/硬件 ID/芯片 ID 或 OEM PK hash） |
| 复位 | `QTQ_RESET` | 无 programmer：`sahara_device_reset` → 失败/需要时 `firehose_reset`；带 programmer：先经 Sahara 上传 programmer，再执行 Firehose reset |
| RAM dump | `QTQ_RAMDUMP` | `sahara_run(NULL, output, filter)`，以 Crash-dump 模式导出内存，不写存储 |
| Sahara kickstart | `QTQ_KICKSTART` | 仅执行 Sahara 镜像传输（可指定串口节点），不进入 Firehose |
| 创建 ZIP / Sahara archive / VIP 摘要 | `QTQ_CREATE_ZIP` / `QTQ_CREATE_ARCHIVE` / `QTQ_CREATE_DIGESTS` | 本地处理：`zipper_write`、`sahara_archive_write`、`vip_gen_*`；摘要模式隐含模拟 |
| UFS provisioning | `QTQ_PROVISION` | 仅允许 `storage=UFS` 且恰好一个 UFS XML；`ufs_load` + `firehose_provision`，可选 `finalize` |

Firehose XML 请求（`third_party/qdl/src/firehose.c`、`ufs.c`）：

- `configure`：`MemoryName`（emmc/nand/ufs/nvme/spinor 对应存储枚举）、`MaxPayloadSizeToTargetInBytes`、`Verbose`、`ZlpAwareHost`、`SkipStorageInit`；必要时用设备协商后的 payload size 重发配置，并通过探针读取探测 512/4096 扇区大小。
- `program`：`SECTOR_SIZE_IN_BYTES`、`num_partition_sectors`、`physical_partition_number`、`start_sector`、`slot`、`filename`（NAND 额外 `PAGES_PER_BLOCK`、`last_sector`、`label`），随后流式发送数据。
- `erase` / `read` / `patch` / `getsha256digest`：分别对应擦除、读回、字节级补丁（`filename=DISK` 等）、分区 SHA256 校验；`getsha256digest` 配合 `skipblock` 时按 512MiB 分块比较以减少重复写入。
- 启动与收尾：`setbootablestoragedrive` 设置 bootable 分区；`power`（`value=reset`，`DelayInSeconds`）执行 Firehose 复位；`ufs` 节点下发 provisioning 参数（`bNumberLU`、`bBootEnable`、LUN 配置、`commit` 等）。
- Sahara 协议命令定义在 `sahara.c`：`HELLO(0x1)`、`HELLO_RESP(0x2)`、`READ_DATA(0x3)`、`END_OF_IMAGE(0x4)`、`DONE(0x5)`、`DONE_RESP(0x6)`、`RESET(0x7)`、`MEM_DEBUG/MEM_READ(0x9/0xa)`、`CMD_READY(0xb)`、`SWITCH_MODE(0xc)`、`EXECUTE(0xd/0xe/0xf)`、64 位变体 `MEM_READ64(0x11)`、`READ_DATA64(0x12)`、`WRITE_DATA(0x14)`。programmer 支持 `.mbn`/`.elf` 拆分或 `Sahara` 镜像映射。

## 8. 界面与模式切换辅助层

- **`AppController`**：QML 根上下文对象，持有各厂商控制器、`TaskController`、`DeviceModel`、`AdbRunner`、`EdlRunner`、`InspectionQueue`、`ConfigStore`、`ThemeManager`、`LanguageManager` 与 `EngineWorker` 线程；负责设备锁定、批处理目标、模式切换状态机和固件跨厂商重定向等。
- **`RockchipController`**：本地 `FirmwareInfo` / 目录解析走 `InspectionQueue` 并带 generation；执行时按行构造有序步骤（Loader → parameter → 分区），统一在 job 末尾通过 `rebootAfter` 触发复位。
- **`AllwinnerController`**：按页面上下文保存固件与结果，构造 `AllwinnerOptions`（模式、分区、校验、后处理、原始镜像、转换参数），并校验数值范围与设备是否存在。
- **`QualcommController`**：维护各上下文配置（storage/transport/debug/xml 列表/raw 操作/镜像映射），在后台线程预览与校验 XML，`buildRequest` 构造 `QualcommOptions`，支持 `Dry run`、`skipReset`、`allowMissing`、`allowFusing`、`skipblock`、`finalize` 等开关。
- **`AdbService` / `AdbRunner`**：`AdbService` 用 `ProcessAdapter` 异步执行 `adb devices -l` 并解析 `usb:` 拓扑，轮询与命令串行化，故障后自动恢复；`AdbRunner` 实现 Rockchip Loader、Allwinner FEL 的 ADB 切换状态机及目标端口确认。`AdbExecutable` 支持环境变量 `ADB` 覆盖、发布包内置路径和 PATH 搜索。
- **`EdlRunner` / `EdlTransport`**：发现 DIAG（串口/自定义 USB/已知 VID-PID 诊断接口）与 ADB 端点，排序建议目标；执行前重新发现并核对完整端点身份，支持 DIAG 版本校验、ADB 重启 EDL、目标同位置 `9008` 等待以及 Windows 驱动未就绪时的诊断分类（`ModeSwitchFailure`）。
- **`AllwinnerSwitchMonitor`**：在发送 FEL 切换命令前准备，按目标 USB 拓扑端口轮询扫描/连接后端；检测连接握手、模式、多接口歧义与设备断开，并把保留的会话交回 `AllwinnerBackend` 供后续烧写复用。
- **其他 GUI 设施**：`ConfigStore`（QSettings INI 配置与日志）、`ThemeManager`、`LanguageManager`（翻译重建注册表 `Retranslatable`）、`DirModel` / `ImageEntryModel` / `KeyValueModel`、`LogModel`、文件选择器与标准位置/书签、`SingleInstanceGuard`、`ApplicationLifecycle`。命令行入口支持 `--vendor`、`--tab`、`--lang`、`--firmware`、`--image-dir`、`--screenshot`。

## 9. 平台适配与第三方构建

```mermaid
flowchart LR
    subgraph Core["跨平台核心"]
        RB["Rockchip UsbTransport"]
        AB["Allwinner UsbWire"]
        QB["Qualcomm qdl_device"]
        ADB["AdbRunner 进程"]
    end

    RB -->|Linux/macOS| L1["libusb (libusb/linux_usbfs.c / darwin_usb.c)"]
    RB -->|Windows| W1["WindowsRockusb.cpp<br/>SetupAPI / DriverAssistant ABI"]
    AB -->|Linux/macOS| L2["libusb bulk 异步传输<br/>+ sunxi_usb_bulk_send/recv 回调"]
    AB -->|Windows| W2["WindowsAllwinner.cpp"]
    QB -->|Linux/macOS/Windows| L3["libusb (qdl usb.c) / QUD (libusb? QUD COM)/ SIM"]
    ADB --> P1["platform::Process<br/>posix_spawnp / CreateProcessW"]
```

- **子模块依赖**：`libusb`、`libefex`、`qdl`、`libzip`、`libxml2` 均通过 `third_party/` 静态构建；`libxml2` 关闭 ICU/Zlib/LZMA，`libzip` 关闭 bzip2/lzma/openssl 等可选依赖；系统 zlib 由 CMake 查找，Windows 由 MinGW 工具链或自定义路径提供。
- **USB 拓扑位置**：`platform/UsbLocation.cpp` 在 macOS 使用 IOKit 位置 ID、Linux 使用 bus + port 链路、Windows 使用设备实例/物理位置路径，并做归一化，支撑模式切换后重新枚举确认与设备身份匹配。
- **权限与驱动**：Linux 通过 `scripts/99-*.rules`（`scripts/install-udev.sh`）授予 USB 访问权限；Windows 通过 `DriverController` / `scripts/*_driver_manifest.cmake` 与内置驱动安装工具安装 Rockusb、Allwinner、Qualcomm 驱动；macOS 无需额外 USB 驱动。
- **打包**：Linux `.deb` 通过 CPack 或 Docker；Windows 使用 `scripts/package_windows.ps1` 收集 MinGW/Qt 运行时并准备内置 ADB；macOS 使用 `scripts/package_macos.sh`（Qt `macdeployqt`、`iconutil`、`diskutil image`、ad-hoc 签名、打包 arm64 ADB）。

## 10. 测试与扩展点

- **测试布局**：`tests/application`（任务/编排）、`tests/platform`（IO/路径/日志/打包脚本）、`tests/backends/{rockchip,allwinner,qualcomm}`（固件解析、协议/流程单元测试）、`tests/gui/{backend,qml,smoke}`（控制器、QML 交互与回归）、`tests/fixtures` 与 `tests/manual`（夹具与人工工具）。测试在 CMake 中通过 `UPGRADE_TOOL_TESTS=ON` 开启，GUI 测试依赖 Qt Test / Qt Quick Test。
- **新增操作步骤**：
  1. 在 `domain/Operation.h` 增加 `Operation` 枚举、参数结构与对应的 `OperationPayload` 类型别名，并加入 `OperationRequest` 的 variant/switch；判定是否本地操作、模拟操作或需要设备。
  2. 在对应 `IDeviceBackend::Supports` 与 `Execute` 中实现执行路径，复用 `DeviceRef`、`Cancellation`、`IUpgradeObserver` 和 `OperationResult`。
  3. 在 `gui/backend/*Controller` 增加 QML 可调用入口和参数校验，在 `gui/OperationSpec.cpp` 增加显示名；必要时在 `gui/qml` 增加页面交互。
  4. 为固件格式、解析边界、失败路径和取消路径补充 `tests/` 覆盖，并确保本地操作不进入设备预检。

## 11. 主要源码索引

| 主题 | 路径 |
|---|---|
| 领域契约与操作定义 | `domain/Backend.h`、`domain/Operation.h`、`domain/Device.h`、`domain/UpgradeObserver.h`、`domain/OperationResult.h` |
| 任务编排 | `application/TaskService.cpp`、`application/TaskRunner.cpp`、`application/BackendRegistry.cpp` |
| 后端装配 | `backends/BackendFactory.cpp`、`backends/DeviceIdentity.h` |
| Rockchip 后端 | `backends/rockchip/UpgradeEngine.cpp`、`FirmwareService.cpp`、`UpgradeOperations.cpp`、`StorageOperations.cpp`、`legacy/Upgrade.cpp`、`legacy/AndroidDevice.cpp`、`legacy/RKComm.cpp` |
| Allwinner 后端 | `backends/allwinner/AllwinnerBackend.cpp`、`Firmware.cpp`、`Convert.cpp`、`Transport.cpp`、`LibusbWire.cpp`、`third_party/libefex/includes/efex-fes.h` |
| Qualcomm 后端 | `backends/qualcomm/QualcommBackend.cpp`、`qdl_bridge.c`、`Discovery.c`、`DevicePolicy.h`、`OperationPolicy.h`、`third_party/qdl/src/{qdl,sahara,firehose,ufs}.c` |
| GUI 编排与模式切换 | `gui/main.cpp`、`gui/EngineWorker.cpp`、`gui/backend/AppController.cpp`、`gui/backend/RockchipController.cpp`、`gui/backend/AllwinnerController.cpp`、`gui/backend/QualcommController.cpp`、`gui/AdbRunner.cpp`、`gui/EdlRunner.cpp`、`gui/EdlTransport.cpp`、`gui/AllwinnerSwitchMonitor.cpp` |
| 平台层 | `platform/Process.cpp`、`platform/LogService.cpp`、`platform/FileLog.cpp`、`platform/UsbContext.cpp`、`platform/UsbLocation.cpp` |
