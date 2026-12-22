#!/usr/bin/env python3
"""Optional batch optimizer for Lingo custom emoji static images.

Resizes static PNG/JPG/WebP images larger than --max-size while preserving
aspect ratio, skips GIF animations untouched, and backs up modified originals
outside the emoji folder by default.
"""

from __future__ import annotations

import argparse
import datetime as dt
import os
import shutil
import subprocess
import sys
from pathlib import Path

SUPPORTED_STATIC = {".png", ".jpg", ".jpeg", ".webp"}


def detect_backend() -> str:
    try:
        from PIL import Image  # noqa: F401
        return "pillow"
    except ImportError:
        pass
    if shutil.which("magick"):
        return "magick"
    if shutil.which("convert") and shutil.which("identify"):
        return "imagemagick"
    if shutil.which("ffmpeg"):
        return "ffmpeg"
    return ""


def get_dimensions(path: Path, backend: str) -> tuple[int, int] | None:
    try:
        if backend == "pillow":
            from PIL import Image
            with Image.open(path) as img:
                return img.width, img.height
        if backend == "magick":
            p = subprocess.run(
                ["magick", "identify", "-format", "%w %h", f"{path}[0]"],
                capture_output=True, text=True
            )
            if p.returncode == 0:
                w, h = p.stdout.strip().split()[:2]
                return int(w), int(h)
        if backend == "imagemagick":
            p = subprocess.run(
                ["identify", "-format", "%w %h", f"{path}[0]"],
                capture_output=True, text=True
            )
            if p.returncode == 0:
                w, h = p.stdout.strip().split()[:2]
                return int(w), int(h)
        if backend == "ffmpeg":
            ffprobe = shutil.which("ffprobe")
            if not ffprobe:
                return None
            p = subprocess.run(
                [ffprobe, "-v", "error", "-select_streams", "v:0",
                 "-show_entries", "stream=width,height", "-of", "csv=p=0:s=x", str(path)],
                capture_output=True, text=True
            )
            if p.returncode == 0 and "x" in p.stdout:
                w, h = p.stdout.strip().split("x")[:2]
                return int(w), int(h)
    except Exception:
        return None
    return None


def resize_image(src: Path, dst: Path, max_size: int, backend: str) -> bool:
    ext = src.suffix.lower()
    if backend == "pillow":
        from PIL import Image
        with Image.open(src) as img:
            img.thumbnail((max_size, max_size), Image.Resampling.LANCZOS)
            kwargs: dict = {}
            if ext == ".png":
                kwargs = {"format": "PNG", "optimize": True}
            elif ext in (".jpg", ".jpeg"):
                if img.mode not in ("RGB", "L"):
                    img = img.convert("RGB")
                kwargs = {"format": "JPEG", "quality": 88, "optimize": True}
            elif ext == ".webp":
                kwargs = {"format": "WEBP", "quality": 85}
            img.save(dst, **kwargs)
        return True
    if backend == "magick":
        cmd = ["magick", str(src), "-resize", f"{max_size}x{max_size}>"]
        if ext in (".jpg", ".jpeg"):
            cmd += ["-quality", "88"]
        elif ext == ".webp":
            cmd += ["-quality", "85"]
        cmd.append(str(dst))
        return subprocess.run(cmd, capture_output=True).returncode == 0
    if backend == "imagemagick":
        cmd = ["convert", str(src), "-resize", f"{max_size}x{max_size}>"]
        if ext in (".jpg", ".jpeg"):
            cmd += ["-quality", "88"]
        elif ext == ".webp":
            cmd += ["-quality", "85"]
        cmd.append(str(dst))
        return subprocess.run(cmd, capture_output=True).returncode == 0
    if backend == "ffmpeg":
        scale_expr = f"scale='min({max_size},iw)':'min({max_size},ih)':force_original_aspect_ratio=decrease"
        cmd = ["ffmpeg", "-y", "-i", str(src), "-vf", scale_expr, str(dst)]
        return subprocess.run(cmd, capture_output=True).returncode == 0
    return False


def iter_candidates(root: Path) -> list[Path]:
    files: list[Path] = []
    if not root.is_dir():
        return files
    for entry in sorted(root.iterdir()):
        if entry.name.startswith("."):
            continue
        if entry.is_file():
            files.append(entry)
        elif entry.is_dir():
            for sub in sorted(entry.iterdir()):
                if not sub.name.startswith(".") and sub.is_file():
                    files.append(sub)
    return files


def main() -> int:
    parser = argparse.ArgumentParser(description="批次縮小 Lingo 自訂表情包中的大型靜態圖檔（跳過 GIF 動畫）")
    parser.add_argument("--dir", type=Path, help="自訂表情包目錄路徑")
    parser.add_argument("--profile", type=str, help="Lingo profile 名稱（搭配預設路徑使用）")
    parser.add_argument("--max-size", type=int, default=256, help="最大寬／高像素（預設：256）")
    parser.add_argument("--backup-dir", type=Path, help="原檔備份目錄（預設於表情包目錄旁建立 custom_emoji_backups）")
    parser.add_argument("--no-backup", action="store_true", help="不備份原檔直接覆寫")
    parser.add_argument("--dry-run", action="store_true", help="僅預覽將處理的檔案，不實際寫入")
    args = parser.parse_args()

    if args.dir:
        root_dir = args.dir.expanduser().resolve()
    else:
        xdg_data = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local" / "share"))
        if args.profile:
            root_dir = (xdg_data / "dino" / "profiles" / args.profile / "custom_emojis").resolve()
        else:
            root_dir = (xdg_data / "dino" / "custom_emojis").resolve()

    if not root_dir.is_dir():
        print(f"找不到目錄：{root_dir}", file=sys.stderr)
        return 1

    backend = detect_backend()
    if not backend:
        print("找不到可用的圖片處理工具，請安裝 python3-pil (Pillow)、imagemagick 或 ffmpeg。", file=sys.stderr)
        return 1

    ts = dt.datetime.now().strftime("%Y%m%d_%H%M%S")
    backup_dir = (
        args.backup_dir.expanduser().resolve()
        if args.backup_dir
        else (root_dir.parent / "custom_emoji_backups" / ts)
    )

    optimized = 0
    skipped_small = 0
    skipped_gif = 0
    errors = 0
    bytes_saved = 0

    print(f"掃描目錄：{root_dir}（工具：{backend}，上限：{args.max_size}x{args.max_size}）")
    for path in iter_candidates(root_dir):
        ext = path.suffix.lower()
        if ext == ".gif":
            skipped_gif += 1
            continue
        if ext not in SUPPORTED_STATIC:
            continue

        dims = get_dimensions(path, backend)
        if dims is None:
            errors += 1
            print(f"[跳過-讀取失敗] {path.relative_to(root_dir)}")
            continue
        w, h = dims
        if w <= args.max_size and h <= args.max_size:
            skipped_small += 1
            continue

        rel = path.relative_to(root_dir)
        old_size = path.stat().st_size
        if args.dry_run:
            print(f"[預覽縮小] {rel} ({w}x{h}, {old_size/1024:.1f} KB)")
            optimized += 1
            continue

        if not args.no_backup:
            dst_backup = backup_dir / rel
            dst_backup.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, dst_backup)

        tmp_path = path.with_name(path.name + ".lingo_opt.tmp")
        try:
            ok = resize_image(path, tmp_path, args.max_size, backend)
            if not ok or not tmp_path.exists():
                raise RuntimeError("resize failed")
            new_size = tmp_path.stat().st_size
            os.replace(tmp_path, path)
            saved = max(0, old_size - new_size)
            bytes_saved += saved
            optimized += 1
            print(f"[已最佳化] {rel} ({w}x{h} -> <={args.max_size}, 節省 {saved/1024:.1f} KB)")
        except Exception as exc:
            if tmp_path.exists():
                tmp_path.unlink(missing_ok=True)
            errors += 1
            print(f"[錯誤] {rel}: {exc}", file=sys.stderr)

    print("---")
    if args.dry_run:
        print(f"預覽完成：預計最佳化 {optimized} 張，跳過小圖 {skipped_small} 張，跳過 GIF {skipped_gif} 張，錯誤 {errors} 張")
    else:
        print(
            f"完成：最佳化 {optimized} 張，節省 {bytes_saved/1024:.1f} KB，"
            f"跳過小圖 {skipped_small} 張，跳過 GIF {skipped_gif} 張，錯誤 {errors} 張"
        )
        if optimized > 0 and not args.no_backup:
            print(f"原檔備份位置：{backup_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
