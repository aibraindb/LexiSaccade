from typing import List, Optional
from PIL import Image, ImageDraw
from app.fibo import COLOR_MAP

def draw_page(image: Image.Image, items: List[dict], links: List[tuple], selected_index: Optional[int]=None) -> Image.Image:
    img = image.convert("RGB")
    d = ImageDraw.Draw(img)
    for idx,it in enumerate(items):
        x0,y0,x1,y1 = it["bbox"]
        col = COLOR_MAP.get(it.get("fibo_key","Unknown"), COLOR_MAP["Unknown"])
        w = 2
        if selected_index is not None and idx==selected_index:
            col="#ff1f1f"; w=4
        d.rectangle((x0,y0,x1,y1), outline=col, width=w)
    for (i,j) in links:
        ax = (items[i]['bbox'][0]+items[i]['bbox'][2])/2; ay = (items[i]['bbox'][1]+items[i]['bbox'][3])/2
        bx = (items[j]['bbox'][0]+items[j]['bbox'][2])/2; by = (items[j]['bbox'][1]+items[j]['bbox'][3])/2
        d.line((ax,ay,bx,by), fill=(52,152,219), width=2)
    return img

def legend_html(COLOR_MAP: dict) -> str:
    chips = []
    for k,hx in COLOR_MAP.items():
        chips.append(f"""
        <span style="display:inline-flex;align-items:center;gap:8px;padding:2px 8px;margin:4px;
                     border:1px solid #eee;border-radius:6px;font-size:12px;white-space:nowrap">
          <span style="width:12px;height:12px;border-radius:2px;background:{hx};display:inline-block"></span>
          <code>{k}</code><span style="color:#999">{hx}</span>
        </span>""")
    return "<div style='display:flex;flex-wrap:wrap;row-gap:6px;column-gap:6px'>" + "".join(chips) + "</div>"
