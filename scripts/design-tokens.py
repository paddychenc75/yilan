#!/usr/bin/env python3
"""从 Swift 界面常量生成离线清单。默认更新，--check 只核对。"""
import argparse
import ast
import json
import operator
import re
import sys
from functools import lru_cache
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "docs/design-tokens-data.js"
CSS_OUTPUT = ROOT / "docs/components/tokens.css"
GROUPS = ("YilanColor", "YilanMetrics", "Theme", "Look")
CONTAINER = re.compile(r"\b(?:enum|struct|class|extension)\s+(?:" + "|".join(GROUPS) + r")\b")
# 只识别类型成员，跳过方法体。私有色板可供别名求值，不进入清单。
PREFIX = r"^\s*((?:(?:@\w+|\w+(?:\(set\))?)\s+)*)"
TYPE = re.compile(PREFIX + r"(?:enum|struct|class|extension)\s+([\w.]+)[^{]*\{")
MEMBER = re.compile(PREFIX + r"static\s+(?:let|var)\s+(\w+)\s*(?::\s*([^={]+?))?\s*([={])")
PRIVATE = re.compile(r"\b(?:fileprivate|private)\s")
STRING = r'"(?:\\.|[^"\\])*"'


def declarations(source):
    # 注释和字符串中的括号不参与配对。保留行号与原始字面量。
    code = re.sub(STRING + r"|//[^\n]*|/\*.*?\*/",
                  lambda m: m[0] if m[0].startswith('"') else " " + "\n" * m[0].count("\n"),
                  source, flags=re.S)
    lines = code.splitlines()
    mask = re.sub(STRING, lambda m: " " * len(m[0]), code).splitlines()
    scopes = [("", False)]
    for i, line in enumerate(mask):
        owner, hidden = scopes[-1]
        typ = TYPE.match(line)
        child = (None, True)
        if typ and owner is not None:
            mods, name = typ.groups()
            path = (owner + "." if owner else "") + name
            if path.split(".")[0] in GROUPS:
                child = (path, hidden or bool(PRIVATE.search(mods)))
        decl = MEMBER.match(line) if owner else None
        if decl:
            mods, name, hint, op = decl.groups()
            start = decl.end() - int(op == "{")
            parts, depth = [], 0
            for j in range(i, len(lines)):
                fragment = mask[j][start:]
                depth += sum(fragment.count(c) for c in "({[") - sum(fragment.count(c) for c in ")}]")
                parts.append(lines[j][start:].strip())
                start = 0
                continued = j + 1 < len(lines) and mask[j + 1].lstrip().startswith(".")
                if depth <= 0 and not continued and parts[-1] and not parts[-1].endswith(("+", "-", "*", "/", ".")):
                    break
            raw = "\n".join(parts).strip()
            if op == "{":
                raw = raw[1:-1].strip()
            if depth or not raw:
                raise ValueError(f"无法读取 {owner}.{name}，第 {i + 1} 行")
            yield owner + "." + name, i + 1, hint or "", raw, hidden or bool(PRIVATE.search(mods))
        for brace in re.findall(r"[{}]", line):
            if brace == "{":
                scopes.append(child)
                child = (None, True)
            else:
                scopes.pop()


OPS = {ast.Add: operator.add, ast.Sub: operator.sub, ast.Mult: operator.mul, ast.Div: operator.truediv}


def number(expr, lookup):
    """只解释常量、引用和四则运算，不执行源码。"""
    def read(node):
        if isinstance(node, ast.Constant) and type(node.value) in (int, float):
            return node.value
        if isinstance(node, (ast.Name, ast.Attribute)):
            result = lookup(ast.unparse(node))
            if isinstance(result, (int, float)):
                return result
        if isinstance(node, ast.BinOp) and type(node.op) in OPS:
            return OPS[type(node.op)](read(node.left), read(node.right))
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.USub):
            return -read(node.operand)
        raise ValueError(expr)
    return read(ast.parse(expr, mode="eval").body)


def byte(channel):
    return f"{int(min(1, max(0, channel)) * 255 + .5):02X}"


def resolver(entries):
    """解析结果为数字、(RGB 或系统色名称, 不透明度)，其余复合类型留给摘要。"""
    @lru_cache(None)
    def resolve(name):
        scope = name.rsplit(".", 1)[0]
        local = {}

        def lookup(key):
            if key in local:
                return local[key]
            parent = scope
            while parent:
                ref = parent + "." + key
                if ref in entries:
                    return resolve(ref)
                parent = parent.rpartition(".")[0]
            if key in entries:
                return resolve(key)
            raise ValueError(key)

        def num(s):
            return number(s.strip(), lookup)

        def parse(s):
            opacity = re.fullmatch(r"(.+)\.(opacity|withAlphaComponent)\(([^()]*)\)", s)
            if opacity:
                base, method, alpha = opacity.groups()
                rgb, a = parse(base)
                return rgb, num(alpha) * (a if method == "opacity" else 1)
            flat = re.fullmatch(r"(?:(?:NS)?Color\(hex:\s*|FolderTileArt\.ink\()(0x\w+)\)", s)
            if flat:
                return f"#{int(flat[1], 16):06X}", 1
            if re.fullmatch(r"(?:NS)?Color\((?:srgbRed|red|white):.*\)", s):
                channels = {k: num(v) for k, v in re.findall(r"(\w+):\s*([^,)]+)", s)}
                keys = ["white"] * 3 if "white" in channels else [next(iter(channels)), "green", "blue"]
                return "#" + "".join(byte(channels[k]) for k in keys), channels.get("alpha", channels.get("opacity", 1))
            if "controlAccentColor" in s or s in ("Color.accentColor", ".accentColor"):
                return "系统强调色", 1
            if "keyboardFocusIndicatorColor" in s:
                return "系统焦点色", 1
            wrap = re.fullmatch(r"(?:NS)?Color\((?:nsColor:\s*)?(.+)\)", s)
            if wrap:
                return parse(wrap[1])
            base = re.fullmatch(r"(?:(?:NS)?Color)?\.(white|black|clear|primary|secondary)", s)
            if base:
                return {"white": "#FFFFFF", "black": "#000000", "clear": "#000000",
                        "primary": "系统主文字", "secondary": "系统次文字"}[base[1]], int(base[1] != "clear")
            if re.fullmatch(r"[a-zA-Z_][\w.]*", s):
                return lookup(s)
            return num(s)

        raw = entries[name]["raw"]
        try:
            for key, expr in re.findall(r"^let (\w+)\s*=\s*(.+)$", raw, re.M):
                local[key] = parse(expr)
            expr = " ".join(raw.rsplit("return ", 1)[-1].split())
            return parse(expr.replace(" .", ".").replace("( ", "(").replace(" )", ")"))
        except (SyntaxError, ValueError, TypeError, KeyError):
            return None

    return resolve


def describe(name, hint, raw, result):
    if isinstance(result, tuple):
        rgb, alpha = result
        value = rgb + (f" · {alpha * 100:.6g}%" if alpha != 1 else "")
        color = rgb + (byte(alpha) if alpha != 1 else "") if rgb.startswith("#") else None
        return "color", value, color
    if result is not None:
        if re.fullmatch(r"YilanMetrics\.(label|compactLabel|smallLabel|caption)Size", name):
            return "type", f"{result:g} pt", None
        if re.search(r"Fade(In|Out|Reduced)?(Delay)?$|Duration$", name):
            return "motion", f"{result:g} 秒", None
        if re.search(r"Opacity$|Dim(med)?$|legacyGlassTint$|\.AccentMix\.|VignetteEdge$", name):
            return "metric", f"{result * 100:.4g}%", None
        if re.search(r"Scale$|Overscan$|CenterY$|ClearUntil$", name):
            return "metric", f"{result:g}", None
        return "metric", f"{result:g} pt", None
    if raw.startswith("CGSize("):
        return "metric", " × ".join(re.findall(r": ([\d.]+)", raw)) + (" 倍" if "Vignette" in name else " pt"), None
    if raw.startswith("Animation."):
        times = re.findall(r"(?:response|dampingFraction|duration): ([\d.]+)", raw)
        if "spring" in raw and len(times) == 2:
            return "motion", f"弹簧 {times[0]} 秒 · 阻尼 {times[1]}", None
        return "motion", ("缓出" if "easeOut" in raw else "自定义曲线") + (f" {times[-1]} 秒" if times else ""), None
    if "Font" in hint or raw.startswith("Font."):
        sizes = re.findall(r"size: ([\d.]+)", raw)
        labels = [v for k, v in ((".regular", "常规"), (".medium", "中等"), (".semibold", "半粗"),
                                ("monospacedDigit", "等宽数字")) if k in raw]
        return "type", " · ".join([s + " pt" for s in sizes] + labels) or "系统字体", None
    if raw.startswith('"'):
        return "type", "文字分隔符", None
    if "Shadow" in hint or raw.startswith("Shadow."):
        return "effect", f"{max(1, raw.count('.drop(') + raw.count('.edge('))} 层阴影", None
    if "Gradient(" in raw:
        return "effect", "线性渐变", None
    if raw.startswith("[") and ("Color(" in raw or "cgColor" in raw):
        return "effect", "多色组合", None
    if "ScrimStop" in hint:
        return "effect", f"遮罩 · {raw.count('.init(')} 个色标", None
    for prefix, label in (("PagerFill", "翻页按钮填充"), ("Rim", "窗口内外描边"), ("BadgeSpec", "角标样式"),
                          ("ThumbSelectedSpec", "缩略图选中样式"), ("TileSelectedSpec", "网格选中样式")):
        if raw.startswith(prefix):
            return "effect", label, None
    return "effect", "复合样式", None


def generate():
    entries = {}
    for file in sorted((ROOT / "app/Yilan/Views").rglob("*.swift")):
        source = file.read_text(encoding="utf-8")
        if not CONTAINER.search(source):
            continue
        for name, line, hint, raw, private in declarations(source):
            if name in entries:
                raise ValueError(f"名称重复 {name}")
            entries[name] = dict(name=name, group=name.split(".")[0], source=file.relative_to(ROOT).as_posix(),
                                 line=line, raw=raw, hint=hint, private=private)
    resolve = resolver(entries)
    rows = []
    for entry in entries.values():
        if entry.pop("private"):
            continue
        name = entry["name"]
        kind, value, color = describe(name, entry.pop("hint"), entry["raw"], resolve(name))
        rows.append(dict(entry, kind=kind, value=value, color=color))
    if {r["group"] for r in rows} != set(GROUPS):
        raise ValueError("未找到全部设计常量分组")
    rows.sort(key=lambda r: (GROUPS.index(r["group"]), r["source"], r["line"]))
    data = ",\n".join("  " + json.dumps(row, ensure_ascii=False) for row in rows)
    return f"window.YILAN_TOKENS = [\n{data}\n];\n", rows


def component_styles(rows):
    # 子文档独立加载基础值。弱选择器让位于系统强调色、高对比度和主题覆盖。
    declarations = []
    for item in rows:
        name = item["name"].split(".")[-1]
        if item["group"] == "YilanColor" and item["color"]:
            declarations.append(f"  --{name}: {item['color']};")
        elif item["group"] == "YilanMetrics":
            unit = {"pt": "px", "秒": "s"}
            amount, suffix = item["value"].rsplit(" ", 1)
            if suffix not in unit or not re.fullmatch(r"-?\d+(?:\.\d+)?", amount):
                raise ValueError(f"组件尺寸或时长单位未知 {item['name']}")
            declarations.append(f"  --yl-{name}: {amount}{unit[suffix]};")
    return ("/* 由 scripts/design-tokens.py 从 Swift 生成。 */\n"
            ":where(:root) {\n" + "\n".join(declarations) + "\n}\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="仅核对数据文件是否与 Swift 源码同步")
    args = parser.parse_args()
    data, rows = generate()
    for output, text in [(OUTPUT, data), (CSS_OUTPUT, component_styles(rows))]:
        if args.check:
            if not output.exists() or output.read_text(encoding="utf-8") != text:
                sys.exit(f"{output.name} 缺失或已过期，请运行 python3 scripts/design-tokens.py")
        else:
            output.write_text(text, encoding="utf-8")
    print(f"已{'核对' if args.check else '生成'} {len(rows)} 项设计常量与组件样式。")


if __name__ == "__main__":
    main()
