"""All Overture places inside a box, by reading only the needed parts of 16 large files on the internet.

    pip install requests pyarrow
    python3 box.py 77.165 28.575 77.275 28.665 delhi.json [release]

Tested on 24 December 2026: 42,912 places for this box, from 55 MB of 13 GB. Nearly all of it is the lists at the
ends of the 16 files, which are the same for every box.
"""
import io
import json
import re
import sys

import pyarrow.parquet as pq
import requests

BUCKET = 'https://overturemaps-us-west-2.s3.amazonaws.com/'
WANT = ('id', 'names', 'bbox', 'confidence', 'categories', 'taxonomy', 'basic_category', 'operating_status', 'websites', 'phones', 'brand')
web = requests.Session()


class Far(io.RawIOBase):
    """A file on a server that is read in ranges."""

    def __init__(self, url, size):
        self.url, self.size, self.at, self.loaded = url, size, 0, 0

    def seekable(self):
        return True

    def readable(self):
        return True

    def tell(self):
        return self.at

    def seek(self, to, whence=0):
        self.at = to if whence == 0 else self.at + to if whence == 1 else self.size + to
        return self.at

    def read(self, count=-1):
        count = self.size - self.at if count < 0 else count
        if count == 0:
            return b''
        answer = web.get(self.url, headers={'Range': f'bytes={self.at}-{self.at + count - 1}'}, timeout=60)
        answer.raise_for_status()
        self.at += len(answer.content)
        self.loaded += len(answer.content)
        return answer.content

    def readinto(self, into):
        data = self.read(len(into))
        into[:len(data)] = data
        return len(data)


def box(x0, y0, x1, y1, release='2026-12-16.0'):
    listing = web.get(BUCKET, params={'list-type': 2, 'prefix': f'release/{release}/theme=places/type=place/', 'max-keys': 1000}, timeout=60).text
    files = zip(re.findall('<Key>([^<]+)</Key>', listing), map(int, re.findall(r'<Size>(\d+)</Size>', listing)))
    found, loaded = [], 0
    for key, size in files:
        far = Far(BUCKET + key, size)
        table = pq.ParquetFile(far)
        info = table.metadata
        names = [info.row_group(0).column(i).path_in_schema for i in range(info.num_columns)]
        col = {k: names.index('bbox.' + k) for k in ('xmin', 'xmax', 'ymin', 'ymax')}
        groups = []
        for g in range(info.num_row_groups):
            s = {k: info.row_group(g).column(i).statistics for k, i in col.items()}
            if s['xmin'].min <= x1 and s['xmax'].max >= x0 and s['ymin'].min <= y1 and s['ymax'].max >= y0:
                groups.append(g)
        if groups:
            columns = [c for c in WANT if any(n == c or n.startswith(c + '.') for n in names)]
            for row in table.read_row_groups(groups, columns=columns).to_pylist():
                if x0 <= row['bbox']['xmin'] <= x1 and y0 <= row['bbox']['ymin'] <= y1:
                    found.append(row)
        loaded += far.loaded
    return found, loaded


if __name__ == '__main__':
    if len(sys.argv) < 6:
        sys.exit(__doc__)
    places, size = box(*map(float, sys.argv[1:5]), *sys.argv[6:7])
    with open(sys.argv[5], 'w', encoding='utf-8') as f:
        json.dump(places, f, ensure_ascii=False, default=str)
    print(len(places), 'places,', round(size / 1e6, 1), 'MB loaded')
