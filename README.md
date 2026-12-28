# arch-psrsu-repo

面向 Arch Linux / CachyOS 的自动化 Pacman 软件仓库，用于在 KDE Wayland 环境下为 AMD 核显/显卡启用 **eDP PSR-SU（局部刷新省电）**，并附带若干上游尚未合入的 DMUB 死机与卡顿修复。

## 包含的软件包

| 软件包 | 说明 |
| :--- | :--- |
| **`amdgpu-psrsu-cachyos`** | 适用于 `linux-cachyos`（`x86_64_v4`）的 `amdgpu` 补丁模块：解禁 PSR-SU、修复多处唤醒/VRR 切换导致的死机与 `PSR_STATE2b` 卡顿，并通过 `depmod` / `modprobe` 无侵入覆盖原厂模块。 |
| **`kwin-psrsu`** | 基于 Arch 官方 `kwin` 构建（`-march=x86-64-v4`），补充 DRM `FB_DAMAGE_CLIPS` 支持以向内核传递局部刷新区域。 |

> `amdgpu-psrsu-cachyos` 精确锁定对应的 `linux-cachyos` 版本。上游发布新内核后仓库会自动跟随构建；在新模块就绪前，`pacman` 会自动阻止内核提前升级以避免版本错配。

## 安装使用

### 1. 导入仓库公钥

```bash
curl -fsSLO https://raw.githubusercontent.com/w568w/arch-psrsu-repo/main/psrsu-repo.asc
sudo pacman-key --add psrsu-repo.asc
sudo pacman-key --lsign-key D83BA8786F37DCDF6181F44C974E0655981EA946
```

### 2. 添加仓库源

在 `/etc/pacman.conf` 中添加：

```ini
[psrsu]
SigLevel = Required DatabaseOptional
Server = https://github.com/w568w/arch-psrsu-repo/releases/download/repo
```

### 3. 安装软件包

```bash
sudo pacman -Syu amdgpu-psrsu-cachyos kwin-psrsu
```

### 4. 开启 KWin 局部刷新

`kwin-psrsu` 默认关闭 damage clips，需通过环境变量启用：

```bash
mkdir -p ~/.config/environment.d
echo 'KWIN_DRM_FB_DAMAGE=1' > ~/.config/environment.d/91-psrsu.conf
```

重启系统即可生效。

## 卸载与还原

随时可以恢复为发行版原厂状态：

```bash
rm -f ~/.config/environment.d/91-psrsu.conf
sudo pacman -R amdgpu-psrsu-cachyos
sudo pacman -S kwin
```

## 适用范围与声明

- 仅针对 **CachyOS `linux-cachyos`（`x86_64_v4`）+ KDE Plasma Wayland** 构建与测试。
- 建议系统保留 `linux-cachyos-lts` 或其他备用内核作为异常时的回退入口。
