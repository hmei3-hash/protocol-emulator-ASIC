#!/usr/bin/env python3
"""Build docs/datasheet.pdf from docs/datasheet/datasheet.html.

  python tools/datasheet.py AREA UTIL FF POWER TILES DIE
fills the {{...}} fields with numbers of the final GDS (PPA_JSON of the gds run).
Needs WeasyPrint (pip install weasyprint).
"""
import os, sys
from weasyprint import HTML

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if len(sys.argv) != 7: sys.exit(__doc__)
keys = ['AREA', 'UTIL', 'FF', 'POWER', 'TILES', 'DIE']
src = open(os.path.join(ROOT, 'docs', 'datasheet', 'datasheet.html'), encoding='utf-8').read()
for k, v in zip(keys, sys.argv[1:]): src = src.replace('{{' + k + '}}', v)
if '{{' in src: sys.exit('unfilled field left in the datasheet')
HTML(string=src, base_url=os.path.join(ROOT, 'docs', 'datasheet')).write_pdf(os.path.join(ROOT, 'docs', 'datasheet.pdf'))
print('docs/datasheet.pdf written')
