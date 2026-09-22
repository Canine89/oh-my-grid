#!/usr/bin/env python3
"""릴리스 노트 도우미.

  python3 scripts/release-notes.py section CHANGELOG.en.md 1.10.2   # "## 1.10.2" 섹션(마크다운)
  printf '%s\n' "$MD" | python3 scripts/release-notes.py html      # 마크다운 → appcast 용 HTML

섹션이 없으면 아무것도 출력하지 않고 종료 코드 1.
지원하는 문법: 불릿(- / *, 두 칸 이상 들여쓰면 하위 목록), 문단, **굵게**, `코드`.
"""
import html
import re
import sys


def section(path, version):
    lines, found = [], False
    with open(path, encoding='utf-8') as f:
        for line in f:
            line = line.rstrip('\n')
            if re.match(r'^## ' + re.escape(version) + r'(\s|$)', line):
                found = True
                continue
            if found and line.startswith('## '):
                break
            if found:
                lines.append(line)
    while lines and not lines[-1].strip():
        lines.pop()
    while lines and not lines[0].strip():
        lines.pop(0)
    return lines if found and lines else None


def inline(text):
    text = html.escape(text, quote=False)
    text = re.sub(r'\*\*(.+?)\*\*', r'<b>\1</b>', text)
    return re.sub(r'`([^`]+)`', r'<code>\1</code>', text)


def to_html(lines):
    out, depth = [], 0
    for line in lines:
        bullet = re.match(r'^(\s*)[-*]\s+(.*)$', line)
        if bullet:
            level = 2 if len(bullet.group(1)) >= 2 else 1
            while depth < level:
                out.append('<ul>')
                depth += 1
            while depth > level:
                out.append('</ul>')
                depth -= 1
            out.append('<li>' + inline(bullet.group(2)) + '</li>')
            continue
        while depth:
            out.append('</ul>')
            depth -= 1
        if line.strip():
            out.append('<p>' + inline(line.strip()) + '</p>')
    while depth:
        out.append('</ul>')
        depth -= 1
    return '\n'.join(out)


if __name__ == '__main__':
    if sys.argv[1] == 'html':
        # CDATA 안에 들어가므로 CDATA 종료 문자열이 본문에 나오면 끊어 둔다.
        print(to_html(sys.stdin.read().splitlines()).replace(']]>', ']]&gt;'))
    else:
        path, version = sys.argv[2:4]
        try:
            lines = section(path, version)
        except FileNotFoundError:
            lines = None
        if not lines:
            sys.exit(1)
        print('\n'.join(lines))
