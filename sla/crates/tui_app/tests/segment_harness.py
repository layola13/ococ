import pathlib, re, sys

src = pathlib.Path(sys.argv[1]).read_text()
outdir = pathlib.Path(sys.argv[2])

a = src.replace('    h_s7_cases(&g);\n', '').replace('    h_s8_cases(&g);\n', '').replace('    h_s9_cases(&g);\n', '')
assert a != src
assert 'h_s7_cases(&g);' not in a.split('fn main()')[1].split('fn h_setup')[0]
assert 'h_s8_cases(&g);' not in a.split('fn main()')[1].split('fn h_setup')[0]
assert 'h_s9_cases(&g);' not in a.split('fn main()')[1].split('fn h_setup')[0]
(outdir / 'harness_a.sla').write_text(a)

groups = {
    'b1': ['h_s7_resize_end', 'h_s7_hover', 'h_s7_select', 'h_s7_scrollbar'],
    'b2': ['h_s7_tabs', 'h_s7_tabs_horizontal', 'h_s7_permission', 'h_s7_panels'],
    'b3': ['h_s7_dialog', 'h_s7_none', 'h_s7_sidebar', 'h_s7_misc'],
    'b4': ['h_s8_paste', 'h_s8_prechain', 'h_s8_terminal', 'h_s8_permission'],
    'b5': ['h_s8_connect', 'h_s8_panels_a', 'h_s8_panels_b'],
    'b6': ['h_s8_panels_c1'],
    'b7': ['h_s8_panels_compact_terminal'],
    'b8': ['h_s8_panels_stats_error'],
    'b9': ['h_s8_panels_plugins'],
    'b10': ['h_s8_dialog'],
    'b11': ['h_s8_global'],
    'b12': ['h_s8_diff'],
    'b13': ['h_s9_image_a', 'h_s9_image_panels_a', 'h_s9_image_panels_b'],
    'b14': ['h_s9_image_panels_c', 'h_s9_image_misc', 'h_s9_connect_image', 'h_s9_cursor_a', 'h_s9_cursor_b'],
}
for name, fns in groups.items():
    calls = ''.join(f'    {fn}(&g);\n' for fn in fns)
    bmain = "fn main() {\n    let g: TaGlobals = ta_globals_new(ta_host_empty());\n" + calls + "}\n"
    b = re.sub(r'fn main\(\) \{.*?\n\}\n', bmain, src, count=1, flags=re.S)
    main_b = b.split('fn main()')[1].split('fn h_setup')[0]
    assert 'h_s6_cases' not in main_b
    for fn in fns:
        assert f'{fn}(&g);' in main_b
    (outdir / f'harness_{name}.sla').write_text(b)
print('segments written')
