#!/usr/bin/env python3
"""把 i18n/*.tsv（每行：中文<TAB>English<TAB>日本語）合并生成 Sources/L10nTable.swift"""
import glob, os, sys
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
en, ja = {}, {}
files = sorted(glob.glob(os.path.join(root, 'i18n', '*.tsv')), key=lambda p: os.path.basename(p) == 'core.tsv')
for p in files:  # core.tsv 最后读：同一句有多个译文时以它为准
    for n, line in enumerate(open(p, encoding='utf-8'), 1):
        line = line.rstrip('\n')
        if not line.strip() or line.startswith('#'):
            continue
        parts = line.split('\t')
        if len(parts) != 3:
            sys.exit(f'{p}:{n}: 需要 3 列，实际 {len(parts)} 列')
        zh, e, j = (x.replace('\\n', '\n').replace('\\t', '\t') for x in parts)
        en[zh] = e; ja[zh] = j
def lit(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n').replace('\t', '\\t') + '"'
out = ['// 自动生成，不要手改：改 i18n/*.tsv 后运行 scripts/gen-l10n.py', 'enum L10nTable {']
for name, d in (('en', en), ('ja', ja)):
    out.append(f'    static let {name}: [String: String] = [')
    for k in sorted(d):
        out.append(f'        {lit(k)}: {lit(d[k])},')
    out.append('    ]' if d else '    :]'.replace('    :]', '    ]'))
out.append('}')
s = '\n'.join(out) + '\n'
s = s.replace('[String: String] = [\n    ]', '[String: String] = [:]')
open(os.path.join(root, 'Sources', 'L10nTable.swift'), 'w', encoding='utf-8').write(s)
print(f'{len(en)} 条')
