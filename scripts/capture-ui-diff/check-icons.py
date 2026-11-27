#!/usr/bin/env python3
"""Compare the audited shared SVG catalog using Chrome and the actual AppKit renderer.

No npm dependencies, app data, WindowServer capture or changes to the prototype.
Swift builds temporary copies with only the internal module import removed.
"""
import argparse
import hashlib
import html
import json
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SIZES = [13, 16, 18, 20, 26, 48]
CENTERS = [200, 280, 360, 440, 520, 640]


def run(output, chrome):
    from PIL import Image, ImageChops, ImageFilter, ImageOps
    output.mkdir(parents=True, exist_ok=True)
    for name in ('icons-browser.png', 'icons-appkit.png', 'comparison.json'):
        (output / name).unlink(missing_ok=True)
    prototype = (ROOT / 'prototype/app.js').read_text().split('const P = {', 1)[1].split('\n};', 1)[0]
    reference = dict(re.findall(r"^  ([\w-]+): '([^']*)',", prototype, re.M))
    catalog = (ROOT / 'macos/Sources/HarborKit/Icons.swift').read_text()
    actual = {name: json.loads(fragment) for name, fragment in re.findall(r'^        "([\w-]+)": (".*"),$', catalog, re.M)}
    names = sorted((reference.keys() & actual.keys()) - {'back'})
    assert len(names) >= 38 and 'laptop' in names
    for name in names:
        if reference[name] != actual[name]: raise RuntimeError('Catalog fragment differs: ' + name)
    height = 32 + 56 * len(names)
    browser_png, native_png = output / 'icons-browser.png', output / 'icons-appkit.png'
    header = '<meta charset="utf-8"><style>*{box-sizing:border-box}html,body{margin:0;background:#fff;width:800px;height:' + str(height) + 'px;overflow:hidden}.label{position:absolute;left:12px;font:13px monospace}svg{position:absolute;color:#1c2333}</style>'
    content = []
    for row, name in enumerate(names):
        cy = 32 + row * 56 + 28
        content.append(f'<span class="label" style="top:{cy-8}px">{html.escape(name)}</span>')
        for size, cx in zip(SIZES, CENTERS):
            content.append(f'<svg width="{size}" height="{size}" style="left:{cx-size/2}px;top:{cy-size/2}px" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">{reference[name]}</svg>')
    page = output / 'icons-reference.html'
    page.write_text(header + ''.join(content))
    source_paths = [ROOT / p for p in ['macos/Sources/HarborKit/Icon.swift', 'macos/Sources/HarborKit/Icons.swift',
                                    'macos/Sources/Harbor/IconImage.swift', 'macos/Sources/Harbor/UICaptureBitmap.swift']]
    with tempfile.TemporaryDirectory(prefix='hb-icon-atlas-') as directory:
        temporary = Path(directory)
        files = []
        for path in source_paths:
            copied = temporary / path.name
            copied.write_text(path.read_text().replace('import HarborKit\n', ''))
            files.append(copied)
        main = temporary / 'main.swift'
        main.write_text('''import AppKit
let names: [String] = ''' + json.dumps(names) + '''
let sizes: [CGFloat] = [13,16,18,20,26,48]
let centers: [CGFloat] = [200,280,360,440,520,640]
final class Atlas: NSView {
 override func draw(_ dirtyRect: NSRect) {
  NSColor.white.setFill();bounds.fill()
  let tint = NSColor(srgbRed:28.0/255,green:35.0/255,blue:51.0/255,alpha:1)
  for (row,name) in names.enumerated() {
   let cy = bounds.height - CGFloat(32+row*56+28)
   (name as NSString).draw(at:NSPoint(x:12,y:cy-8),withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:13,weight:.regular),.foregroundColor:tint])
   for (size,cx) in zip(sizes,centers) {
    hbIcon(name,size:size,tint:tint).draw(in:NSRect(x:cx-size/2,y:cy-size/2,width:size,height:size))
   }
  }
 }
}
let view=Atlas(frame:NSRect(x:0,y:0,width:800,height:''' + str(height) + '''))
let bitmap=UICaptureBitmap(width:800,height:''' + str(height) + ''')!
bitmap.paint(view,in:view.bounds)
try bitmap.png!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
''')
        module_cache = output / 'swift-module-cache'
        with (output / 'native-build.log').open('w') as log:
            subprocess.run(['swiftc', '-D', 'DEBUG', '-module-cache-path', str(module_cache),
                            *map(str, files), str(main), '-o', str(temporary / 'atlas')], check=True,
                           stdout=log, stderr=subprocess.STDOUT)
        subprocess.run([str(temporary / 'atlas'), str(native_png)], check=True)
        command = [str(chrome), '--headless=new', '--disable-gpu', '--hide-scrollbars', '--no-first-run',
                   '--no-default-browser-check', '--disable-background-networking', '--disable-extensions',
                   '--force-device-scale-factor=1', '--run-all-compositor-stages-before-draw',
                   '--virtual-time-budget=1000', '--user-data-dir=' + str(temporary / 'chrome-profile'),
                   '--window-size=800,' + str(height), '--screenshot=' + str(browser_png), page.as_uri()]
        with (output / 'browser.log').open('w') as log:
            subprocess.run(command, check=True, timeout=60, stdout=log, stderr=subprocess.STDOUT)
    browser, native = Image.open(browser_png).convert('RGB'), Image.open(native_png).convert('RGB')
    assert browser.size == native.size == (800, height)
    rows = []
    for index, name in enumerate(names):
        cy = 32 + index * 56 + 28
        for size, cx in zip(SIZES, CENTERS):
            box = (cx-28, cy-28, cx+28, cy+28)
            a, b = browser.crop(box), native.crop(box)
            # Antialiasing differs between Chrome and Core Graphics. Compare
            # ink support with a one-pixel allowance, and report pixel error.
            masks = [ImageOps.grayscale(image).point(lambda value: 255 if value < 220 else 0) for image in (a,b)]
            bounds = [mask.getbbox() for mask in masks]
            if any(bound is None for bound in bounds): raise RuntimeError('Empty rendered icon: ' + name)
            def outside(ink, reference):
                overlap = ImageChops.multiply(ink, reference.filter(ImageFilter.MaxFilter(3)))
                return sum(ImageChops.subtract(ink, overlap).getdata()) / max(1, sum(ink.getdata()))
            miss = max(outside(masks[0], masks[1]), outside(masks[1], masks[0]))
            error = sum(ImageChops.difference(a,b).convert('L').getdata()) / (56*56*255)
            rows.append({'name': name, 'size': size, 'browser_bounds': bounds[0], 'appkit_bounds': bounds[1],
                         'unmatched_ink_fraction_at_1px': miss, 'mean_absolute_pixel_error': error})
    sha = lambda path: hashlib.sha256(path.read_bytes()).hexdigest()
    failures = [row for row in rows if row['unmatched_ink_fraction_at_1px'] > 0.10 or row['mean_absolute_pixel_error'] > 0.035]
    report = {'icons':len(names),'sizes':SIZES,'samples':rows,'failed':failures,
              'git_revision':subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip(),
              'browser_version':subprocess.check_output([str(chrome),'--version'],text=True).strip(),
              'stroke_width':1.7,'viewBox':24,'tint':'#1c2333','space':'sRGB',
              'source_sha256':{str(p.relative_to(ROOT)):sha(p) for p in source_paths},
              'prototype_sha256':sha(ROOT/'prototype/app.js'),
              'png_sha256':{'browser':sha(browser_png),'appkit':sha(native_png)}}
    (output/'comparison.json').write_text(json.dumps(report,indent=2)+'\n')
    print(f'{len(names)} SVG icons × {len(SIZES)} sizes = {len(rows)} samples; {len(failures)} outside raster tolerance', flush=True)
    if failures:
        print(json.dumps(failures,indent=2))
        raise SystemExit(1)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out',type=Path,default=ROOT/'.cache/ui-fixes/icon-atlas')
    parser.add_argument('--chrome',type=Path,default=Path('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'))
    args=parser.parse_args()
    run(args.out.resolve(),args.chrome)
