# -*- coding: utf-8 -*-
"""Merge images into one PDF (shared by image-to-pdf and image-downloader)."""

import os

from PIL import Image
from natsort import natsorted

IMAGE_EXTENSIONS = ('.jpg', '.jpeg', '.png', '.bmp', '.gif')


def merge_images_to_pdf(image_folder, output_pdf, extensions=IMAGE_EXTENSIONS):
    """Merge the folder's images in natural order; return how many pages were written."""
    pages = []
    for name in natsorted(f for f in os.listdir(image_folder) if f.lower().endswith(extensions)):
        try:
            pages.append(Image.open(os.path.join(image_folder, name)).convert('RGB'))
            print(f"加入圖片: {name}")
        except Exception as e:
            print(f"無法讀取圖片 {name}: {e}")
    if pages:
        pages[0].save(output_pdf, save_all=True, append_images=pages[1:])
    return len(pages)
