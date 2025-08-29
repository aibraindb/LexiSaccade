import io
from typing import List, Dict, Any
from PIL import Image
import fitz

def pdf_to_pages(pdf_path: str, zoom: float=2.0) -> List[Dict[str, Any]]:
    doc = fitz.open(pdf_path)
    pages = []
    for pno in range(len(doc)):
        page = doc.load_page(pno)
        mat = fitz.Matrix(zoom, zoom)
        pix = page.get_pixmap(matrix=mat, alpha=False)
        img = Image.open(io.BytesIO(pix.tobytes("png")))
        items = []
        for x0,y0,x1,y1,txt,*_ in page.get_text("blocks"):
            if txt and txt.strip():
                items.append({"bbox": (x0*zoom, y0*zoom, x1*zoom, y1*zoom), "text": txt.strip()})
        pages.append({"page": pno, "image": img, "items": items})
    doc.close()
    return pages
