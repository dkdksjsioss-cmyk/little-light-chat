# little-light-chat
一起享受聊天樂趣
from pathlib import Path
src = Path("/mnt/data/little-light-chat-new.html")
dst = Path("/mnt/data/index.html")
dst.write_bytes(src.read_bytes())
print(f"已重新整理成 GitHub Pages 首頁檔名：{dst}（{dst.stat().st_size} bytes）")
