# arch-psrsu-repo

通过 GitHub Actions 自动构建并托管私有 Arch Linux Pacman 仓库，用于为 `linux-cachyos`（`x86_64_v4`）提供带 PSR-SU 与 DMUB 活锁修复的 `amdgpu-psrsu-cachyos` 模块覆盖包，以及带 `FB_DAMAGE_CLIPS` 支持的 `kwin-psrsu` 补丁包。

## 目录结构

```text
.
├── .github/workflows/build-repo.yml          # 每 6 小时巡检 + 并行构建 + GPG 签名 + 发布并清理旧资产
├── packages/
│   ├── amdgpu-psrsu-cachyos/
│   │   ├── PKGBUILD                          # 稀疏克隆 CachyOS/linux drivers/gpu，动态推导目标内核并锁版本
│   │   ├── amdgpu-psrsu.install              # 按 pkgbase 自动定位 linux-cachyos 执行 depmod 与 booster 重建
│   │   └── amdgpu-psrsu.patch                # 5 处 PSR-SU / DMUB 修复补丁
│   └── kwin-psrsu/
│       └── kwin-fb-damage.patch              # KWin Wayland FB_DAMAGE_CLIPS 补丁（构建时严格校验官方 tag）
├── scripts/
│   ├── setup-cachyos-repo.sh                 # CI 容器内配置 [cachyos-znver4] 与 x86_64_v4 并执行完整同步
│   └── check-upstream.sh                     # 比对上游版本与 Release 现有资产，无状态自动递增 pkgrel
├── .gitignore
└── README.md
```

## 设计要点

- **无状态与自动清理**：不向 Git 回写状态文件，直接比对 GitHub Release `repo` 中已发布的 `.pkg.tar.zst` 资产；发布新包后自动清理不再被 `psrsu.db.tar.zst` 引用的旧包资产。
- **版本锁防错配**：`amdgpu-psrsu-cachyos` 在 `package()` 中声明 `depends=("linux-cachyos=<ver>")`。上游刚发新内核而 CI 尚未编完（或 patch 冲突）时，`pacman -Syu` 会安全中止，不会把系统升坏。
- **独立包名 `kwin-psrsu`**：声明 `provides=("kwin=${pkgver}")` 与 `conflicts=('kwin')`，彻底与 `[extra]` / `[extra-x86-64-v4]` 中的原厂 `kwin` 解耦，不依赖 `pacman.conf` 仓库顺序，也无需版本号覆写技巧；版本号遵循 `<上游版本>.<N>`（如 `6.8.4-3.1`）。
- **原生 `depmod` + `booster` 接管**：通过 `/etc/depmod.d/amdgpu-psrsu.conf`（`override amdgpu * updates`）、`/etc/modprobe.d/amdgpu-psrsu.conf`（纳入 `backup=()` 保护本地修改）和 `.install` 脚本自动生效，卸包即完整还原。

## 首次部署步骤

### 1. 生成仓库签名用无密码专用 GPG 密钥

```bash
gpg --batch --passphrase '' --quick-generate-key "PSR-SU Arch Repo <psrsu-repo@local>" ed25519 sign 0
KEY_FPR=$(gpg --list-secret-keys --with-colons "PSR-SU Arch Repo" | awk -F: '/^fpr:/ {print $10; exit}')
gpg --armor --export "${KEY_FPR}" > psrsu-repo.asc
gpg --armor --export-secret-keys "${KEY_FPR}" > psrsu-repo.key
```

> 请勿将 `psrsu-repo.key` 提交到 Git。

### 2. 推送到 GitHub 并配置 Secret

1. 在 GitHub 创建公开仓库 `arch-psrsu-repo`（若建私有仓库，需另配静态反代或 Cloudflare R2 分发）。
2. 在仓库 **Settings → Secrets and variables → Actions** 中添加：
   - `REPO_GPG_PRIVATE_KEY`：`psrsu-repo.key` 的完整内容。
3. 推送 `main` 分支，GitHub Actions 会自动触发首次构建并创建名为 `repo` 的 Release。

### 3. 本机接入私有仓库

1. 导入并信任公钥：
   ```bash
   sudo pacman-key --add psrsu-repo.asc
   sudo pacman-key --lsign-key "${KEY_FPR}"
   ```
2. 在 `/etc/pacman.conf` 任意位置加入：
   ```ini
   [psrsu]
   SigLevel = Required DatabaseOptional
   Server = https://github.com/w568w/arch-psrsu-repo/releases/download/repo
   ```
   *(未配置 `REPO_GPG_PRIVATE_KEY` 时，测试期可临时将 `SigLevel` 设为 `Optional TrustAll`。)*

### 4. 从 `/srv/ssd/psrsu-exp` 迁移到包管理

```bash
# 1. 恢复原厂默认启动项并清理旧的野镜像/条目
sudo bootctl set-default arch-cachyos.conf
sudo rm -f /boot/booster-linux-cachyos-psrsu.img /boot/loader/entries/arch-cachyos-psrsu.conf

# 2. 从私有仓库安装两个包（pacman 会提示用 kwin-psrsu 替换 kwin，并自动重建 booster 镜像）
sudo pacman -Syu amdgpu-psrsu-cachyos kwin-psrsu
```

## 回滚

- **回滚 KWin**：执行 `sudo pacman -S kwin` 即可一键切回原厂 `kwin`。
- **回滚内核模块**：若极端情况下主线内核进入桌面异常，开机按空格选 `Arch Linux (CachyOS LTS)` 进入系统，执行 `sudo pacman -R amdgpu-psrsu-cachyos` 即可完整还原原厂 `amdgpu` 模块、内核参数与 booster 镜像。
