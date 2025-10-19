# iPhone USB Tether Gateway

English version: [README.en.md](README.en.md)

---

## これは何か
iPhone を USB テザリングで接続した Ubuntu PC を、下流側（家庭用ルーターなど）へインターネットを中継するゲートウェイとして動作させるツールです。USB の抜き差しを自動検知し、GUI／ヘッドレスどちらでも共有を自動開始・停止できます。iptables は使わず **nftables** と **dnsmasq** を利用します。

主な機能:
- udev + systemd による iPhone 自動検知と共有の開始/停止
- nftables での NAT・フォワード設定テンプレート
- dnsmasq による DHCP/DNS 配布（設定値は runtime 生成）
- Tkinter GUI（状態表示、ログ、切断時の自動終了）
- ヘッドレスモード、Polkit サンプル、ワンコマンド導入/削除スクリプト

対応環境:
- **Ubuntu 22.04 LTS 以降** を想定（systemd 利用の Linux であれば応用可）

---

## インストール前の準備
1. 必要パッケージ（GUI を使わない場合でも `python3-tk` はインストーラーが確認します）:
   ```bash
   sudo apt-get update
   sudo apt-get install -y python3-tk dnsmasq nftables
   ```
   > 既に導入済みなら再インストールは不要です。

2. リポジトリを取得（任意の作業ディレクトリで）:
   ```bash
   git clone https://github.com/your-account/iphone-usb-tether-gateway.git
   cd iphone-usb-tether-gateway
   ```

3. 依存チェックを単体で確認したい場合:
   ```bash
   ./scripts/deps_check.sh
   ```

---

## クイックセットアップ（最短手順）
1. インストーラーを実行:
   ```bash
   sudo ./install/install.sh
   ```
   - `/usr/local/lib/iphone-gateway` にスクリプトとテンプレートを配置
   - `/usr/local/bin` に操作用ラッパー (`iphone-gateway-setup` など) を配置
   - systemd ユニット、udev ルール、デスクトップエントリを導入
   - `/etc/iphone-gateway/gateway.env` が未作成または空ならテンプレートを書き込み
   - 既存設定がある場合は `/etc/iphone-gateway/gateway.env.example` を生成

2. 設定ファイルを編集:
   ```bash
   sudo nano /etc/iphone-gateway/gateway.env
   ```
   代表的な項目は以下の通りです。

   | 変数 | 役割 | 例 |
   | ---- | ---- | -- |
   | `LAN_IF` | ルーター側のインターフェース名 | `enp4s0` |
   | `LAN_CIDR` | LAN 側ゲートウェイ/サブネット | `192.168.137.1/24` |
   | `DHCP_RANGE_START` / `DHCP_RANGE_END` | DHCP で配布する IP 範囲 | `192.168.137.50` / `192.168.137.150` |
   | `DNS_SERVERS` | 上流 DNS (カンマ区切り) | `1.1.1.1,8.8.8.8` |
   | `GUI_USERS` | iPhone 接続時に GUI を自動起動するユーザー | `tane` |
   | `HEADLESS_AUTO_START` | iPhone 接続時にヘッドレスサービスを自動開始 | `yes` / `no` |

   > `LAN_GATEWAY_IP` を未設定の場合は `LAN_CIDR` の IP がゲートウェイとして使用されます。

3. ルーター設定例:
   - 固定 IP 運用: ルーター WAN を `192.168.137.2/24`、ゲートウェイを `192.168.137.1` に設定
   - DHCP 受け: 上記 DHCP レンジ内でアドレスを割り当て、ゲートウェイ `192.168.137.1`

---

## サービスの有効化
iPhone の抜き差しに合わせて共有を開始したい場合は、必要なサービスを有効化します。

### GUI モード
1. GUI に必要な環境変数を `/etc/iphone-gateway/gui-<user>.env` に記述（Xorg 例）:
   ```
   DISPLAY=:0
   XAUTHORITY=/home/<user>/.Xauthority
   XDG_RUNTIME_DIR=/run/user/$(id -u <user>)
   ```
   Wayland 利用時は `WAYLAND_DISPLAY` の追記も検討してください。
2. サービスを有効化:
   ```bash
   sudo systemctl enable --now iphone-gateway-gui@${USER}.service
   ```

### ヘッドレスモード
常時 CLI で共有を行いたい場合:
```bash
sudo systemctl enable --now iphone-gateway.service
```
`HEADLESS_AUTO_START=yes` に設定すると、iPhone を挿したタイミングで自動起動します。

### ホットプラグの挙動
`scripts/hotplug_event.sh` が udev から呼ばれ、`GUI_USERS` / `HEADLESS_AUTO_START` に基づきサービスを start/stop。停止時は dnsmasq の終了、nftables ルールの flush、LAN IP の削除まで自動で行います。

---

## 手動操作コマンド
インストール後は以下のラッパーが利用できます:
```bash
sudo iphone-gateway-setup   # 共有開始
sudo iphone-gateway-stop    # 共有停止
iphone-gateway-gui          # GUI を手動起動
```
GUI は `pkexec` 経由で権限を取得し、ランタイムロックで多重起動を防ぎます。

---

## 動作確認とログ
- GUI/サービスログ: `journalctl -u iphone-gateway-gui@${USER}.service -b`
- dnsmasq ログ: `/var/log/dnsmasq-iphone.log`
- udev モニタ: `sudo udevadm monitor --udev`
- nftables 状態: `sudo nft list ruleset`
- ホットプラグログ: `journalctl -t iphone-gateway-hotplug`

GUI が突然終了した場合は iPhone の切断を確認してください（切断時は共有を停止して GUI も退出します）。

---

## Polkit 連携（任意）
GUI ボタン操作でのパスワード入力を減らしたい場合は、以下の手順で Polkit ルールを有効化できます。
```bash
sudo groupadd -f iphone-gateway
sudo usermod -aG iphone-gateway ${USER}
sudo cp /etc/polkit-1/rules.d/10-iphone-gateway.rules.example /etc/polkit-1/rules.d/10-iphone-gateway.rules
sudo systemctl restart polkit
```
この設定では `iphone-gateway` グループに所属するユーザーが `setup_gateway.sh` / `stop_gateway.sh` を無認証で実行できます。対象を限定するなど適切に管理してください。

---

## アンインストール
```bash
sudo ./install/uninstall.sh
```
インストールしたファイルを削除し、`/etc/iphone-gateway` を `*.backup-<timestamp>` として退避します。不要になったら手動で削除してください。

---

## ディレクトリ構成
```
config/      初期設定テンプレート (gateway.env)
scripts/     共有開始/停止/依存確認/ホットプラグスクリプト
nft/         nftables ルールテンプレート
dnsmasq/     dnsmasq 設定テンプレート
system/      systemd ユニット、udev ルール、Polkit サンプル
gui/         Tkinter GUI とデスクトップエントリ
install/     インストール・アンインストールスクリプト
```

---

## セキュリティに関する注意
- 他のファイアウォールツールと併用する場合、nftables ルールとの競合に注意してください。
- dnsmasq は root 権限でフォアグラウンド起動します。既存の dnsmasq/systemd-resolved と重複しないよう管理してください。
- Polkit ルールを有効化する場合は付与範囲を最小限にし、不必要な権限拡張を避けてください。
- udev と systemd による自動実行は環境に応じて十分検証した上で本番運用してください。

---

## 変更履歴
更新内容は [CHANGELOG.md](CHANGELOG.md) を参照してください。

## ライセンス
MIT License — 詳細は [LICENSE](LICENSE) を参照してください。
