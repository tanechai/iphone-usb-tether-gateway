#!/usr/bin/env python3
"""Tkinter GUI to control the iPhone USB tether gateway."""
from __future__ import annotations

import os
import shutil
import shlex
import subprocess
import threading
from datetime import datetime
from pathlib import Path
from typing import Callable, Dict, Iterable, Optional
import tkinter as tk
from tkinter import ttk, messagebox

POLL_INTERVAL = 3000  # milliseconds
LOG_LIMIT = 200


class GatewayGUI:
    def __init__(self) -> None:
        self.root = tk.Tk()
        self.root.title("iPhone USB Gateway")
        self.root.protocol("WM_DELETE_WINDOW", self.on_exit)

        self.connection_var = tk.StringVar(value="判定中")
        self.sharing_var = tk.StringVar(value="判定中")
        self.log_buffer: list[str] = []

        self.command_in_progress = False
        self.exit_after_command = False
        self.auto_shutdown_triggered = False
        self.share_active = False
        self.last_detect_error: Optional[str] = None
        self.last_state_error: Optional[str] = None

        self.script_dir = self.resolve_script_dir()
        self.config_path, self.config = self.load_configuration()
        self.runtime_dir = Path(self.config.get("RUNTIME_DIR", "/run/iphone-gateway"))
        self.state_file = self.runtime_dir / "state"

        self.setup_script = self.resolve_script("setup_gateway.sh")
        self.stop_script = self.resolve_script("stop_gateway.sh")
        self.detect_script = self.resolve_script("detect_iphone_iface.sh")

        self.pkexec_path = shutil.which("pkexec")
        self.start_button: Optional[ttk.Button] = None
        self.stop_button: Optional[ttk.Button] = None
        self.exit_button: Optional[ttk.Button] = None

        self.build_ui()
        if not self.detect_script:
            self.log("detect_iphone_iface.sh が見つかりません。接続状態を監視できません。")
        if not self.setup_script or not self.stop_script:
            self.log("共有制御スクリプトが不足しています。インストール手順を確認してください。")
        if self.config_path is None:
            self.log("設定ファイルを検出できませんでした。デフォルト値を使用します。")
        self.log("GUI初期化完了")

        self.root.after(500, self.poll_status)

    # UI -----------------------------------------------------------------
    def build_ui(self) -> None:
        main_frame = ttk.Frame(self.root, padding=(12, 12, 12, 12))
        main_frame.grid(row=0, column=0, sticky="nsew")

        self.root.columnconfigure(0, weight=1)
        self.root.rowconfigure(0, weight=1)

        status_frame = ttk.LabelFrame(main_frame, text="ステータス")
        status_frame.grid(row=0, column=0, sticky="ew")

        ttk.Label(status_frame, text="iPhone接続:").grid(row=0, column=0, sticky="w")
        ttk.Label(status_frame, textvariable=self.connection_var).grid(row=0, column=1, sticky="w")

        ttk.Label(status_frame, text="共有状態:").grid(row=1, column=0, sticky="w")
        ttk.Label(status_frame, textvariable=self.sharing_var).grid(row=1, column=1, sticky="w")

        button_frame = ttk.Frame(main_frame)
        button_frame.grid(row=1, column=0, pady=(10, 10), sticky="ew")

        self.start_button = ttk.Button(button_frame, text="共有開始", command=self.on_start)
        self.start_button.grid(row=0, column=0, padx=5)
        self.stop_button = ttk.Button(button_frame, text="共有停止", command=self.on_stop)
        self.stop_button.grid(row=0, column=1, padx=5)
        self.exit_button = ttk.Button(button_frame, text="終了", command=self.on_exit)
        self.exit_button.grid(row=0, column=2, padx=5)

        log_frame = ttk.LabelFrame(main_frame, text="ログ")
        log_frame.grid(row=2, column=0, sticky="nsew")
        main_frame.rowconfigure(2, weight=1)

        self.log_text = tk.Text(log_frame, height=12, wrap="word", state="disabled")
        self.log_text.grid(row=0, column=0, sticky="nsew")
        log_frame.rowconfigure(0, weight=1)
        log_frame.columnconfigure(0, weight=1)

        scrollbar = ttk.Scrollbar(log_frame, orient="vertical", command=self.log_text.yview)
        scrollbar.grid(row=0, column=1, sticky="ns")
        self.log_text.configure(yscrollcommand=scrollbar.set)

    # Configuration ------------------------------------------------------
    def load_configuration(self) -> tuple[Optional[Path], Dict[str, str]]:
        candidates: Iterable[Path] = []
        env_path = os.environ.get("IPG_CONFIG")
        if env_path:
            candidates = [Path(env_path)]
        else:
            candidates = [
                Path("/etc/iphone-gateway/gateway.env"),
                Path(__file__).resolve().parents[1] / "config" / "gateway.env",
            ]
        for path in candidates:
            if path.is_file():
                return path, self.parse_env(path)
        return None, {}

    @staticmethod
    def parse_env(path: Path) -> Dict[str, str]:
        data: Dict[str, str] = {}
        import shlex

        with path.open("r", encoding="utf-8") as handle:
            for line in handle:
                stripped = line.strip()
                if not stripped or stripped.startswith('#') or '=' not in stripped:
                    continue
                key, value = stripped.split('=', 1)
                key = key.strip()
                try:
                    parts = shlex.split(value, posix=True)
                except ValueError:
                    continue
                if not parts:
                    data[key] = ""
                else:
                    data[key] = parts[0] if len(parts) == 1 else ' '.join(parts)
        return data

    # Path resolution ----------------------------------------------------
    def resolve_script_dir(self) -> Path:
        env_dir = os.environ.get("IPG_SCRIPT_DIR")
        if env_dir:
            path = Path(env_dir)
            if path.is_dir():
                return path
        candidates = [
            Path("/usr/local/lib/iphone-gateway/scripts"),
            Path(__file__).resolve().parents[1] / "scripts",
        ]
        for path in candidates:
            if path.is_dir():
                return path
        return Path(__file__).resolve().parents[1] / "scripts"

    def resolve_script(self, name: str) -> Optional[Path]:
        candidate = self.script_dir / name
        return candidate if candidate.is_file() else None

    # Logging ------------------------------------------------------------
    def log(self, message: str) -> None:
        timestamp = datetime.now().strftime("%H:%M:%S")
        entry = f"[{timestamp}] {message}"
        self.log_buffer.append(entry)
        if len(self.log_buffer) > LOG_LIMIT:
            self.log_buffer = self.log_buffer[-LOG_LIMIT:]
        self.log_text.configure(state="normal")
        self.log_text.delete("1.0", tk.END)
        self.log_text.insert(tk.END, "\n".join(self.log_buffer) + "\n")
        self.log_text.configure(state="disabled")
        self.log_text.see(tk.END)

    # Status polling -----------------------------------------------------
    def poll_status(self) -> None:
        connected = self.check_iphone()
        sharing = self.check_gateway()

        if connected:
            self.connection_var.set("接続中")
        else:
            self.connection_var.set("未接続")

        if sharing:
            self.sharing_var.set("稼働中")
        else:
            self.sharing_var.set("停止")

        previous_share = self.share_active
        self.share_active = sharing

        if not connected and sharing and not self.auto_shutdown_triggered:
            self.auto_shutdown_triggered = True
            self.log("iPhone切断を検出。共有停止を実行しGUIを終了します。")
            self.run_privileged(self.stop_script, "自動停止", callback=self.root.destroy)
            return

        if previous_share != sharing:
            state_text = "開始" if sharing else "停止"
            self.log(f"共有状態が更新されました: {state_text}")

        self.root.after(POLL_INTERVAL, self.poll_status)

    def check_iphone(self) -> bool:
        if not self.detect_script or not self.detect_script.is_file():
            return False
        try:
            result = subprocess.run(
                [str(self.detect_script)],
                check=False,
                capture_output=True,
                text=True,
                timeout=5,
            )
        except (subprocess.TimeoutExpired, OSError) as exc:
            error = f"インターフェース検出エラー: {exc}"
            if error != self.last_detect_error:
                self.log(error)
            self.last_detect_error = error
            return False
        self.last_detect_error = None
        return result.returncode == 0 and result.stdout.strip() != ""

    def check_gateway(self) -> bool:
        try:
            with self.state_file.open("r", encoding="utf-8") as handle:
                for line in handle:
                    if line.startswith("state="):
                        return line.split("=", 1)[1].strip() == "running"
        except FileNotFoundError:
            return False
        except OSError as exc:
            error = f"状態ファイル読み込みエラー: {exc}"
            if error != self.last_state_error:
                self.log(error)
            self.last_state_error = error
            return False
        self.last_state_error = None
        return False

    # Command execution --------------------------------------------------
    def on_start(self) -> None:
        if self.command_in_progress:
            return
        if not self.setup_script:
            messagebox.showerror("設定エラー", "setup_gateway.sh が見つかりません。")
            return
        self.run_privileged(self.setup_script, "共有開始")

    def on_stop(self) -> None:
        if self.command_in_progress:
            return
        if not self.stop_script:
            messagebox.showerror("設定エラー", "stop_gateway.sh が見つかりません。")
            return
        self.run_privileged(self.stop_script, "共有停止")

    def build_privileged_command(self, script: Path) -> list[str]:
        quoted_script = shlex.quote(str(script))
        if self.config_path is not None:
            quoted_config = shlex.quote(str(self.config_path))
            payload = f"CONFIG_FILE={quoted_config} {quoted_script}"
        else:
            payload = quoted_script
        shell_command = ["/bin/sh", "-c", payload]
        return [self.pkexec_path or "pkexec", *shell_command]

    def run_privileged(self, script: Optional[Path], label: str, callback: Optional[Callable[[], None]] = None) -> None:
        if not script:
            self.log(f"{label}: スクリプトが存在しません")
            return
        if not (self.pkexec_path or shutil.which("pkexec")):
            self.log("pkexec が見つかりません。root 権限で操作できません。")
            return

        command = self.build_privileged_command(script)
        self.command_in_progress = True
        self.update_buttons()
        self.log(f"{label} を実行中...")

        def task() -> None:
            try:
                result = subprocess.run(
                    command,
                    check=False,
                    capture_output=True,
                    text=True,
                )
                if result.returncode == 0:
                    self.log(f"{label} 完了")
                else:
                    stderr = result.stderr.strip() or result.stdout.strip()
                    if "dismissed" in stderr.lower():
                        self.log(f"{label} はユーザーによりキャンセルされました")
                    else:
                        self.log(f"{label} 失敗: {stderr}")
            except OSError as exc:
                self.log(f"{label} 実行エラー: {exc}")
            finally:
                self.command_in_progress = False
                self.root.after(0, self.update_buttons)
                self.root.after(0, self.poll_status)
                if callback:
                    self.root.after(0, callback)
                if self.exit_after_command and not callback:
                    self.root.after(0, self.root.destroy)

        threading.Thread(target=task, daemon=True).start()

    def update_buttons(self) -> None:
        state = tk.DISABLED if self.command_in_progress else tk.NORMAL
        if self.start_button:
            self.start_button.configure(state=state)
        if self.stop_button:
            self.stop_button.configure(state=state)

    # Exit handling ------------------------------------------------------
    def on_exit(self) -> None:
        if self.command_in_progress:
            self.exit_after_command = True
            self.log("コマンド完了後に終了します。")
            return
        if self.share_active and self.stop_script:
            self.exit_after_command = True
            self.log("終了前に共有を停止します。")
            self.run_privileged(self.stop_script, "終了前停止", callback=self.root.destroy)
            return
        self.root.destroy()

    # Utility ------------------------------------------------------------
    @staticmethod
    def start() -> None:
        gui = GatewayGUI()
        gui.root.minsize(420, 320)
        gui.root.mainloop()


if __name__ == "__main__":
    GatewayGUI.start()
