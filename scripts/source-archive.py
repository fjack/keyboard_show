"""Create a clean, reproducible source handoff without working logs and hardware backups."""
from pathlib import Path
from zipfile import ZipFile,ZIP_DEFLATED
root = Path(__file__).resolve().parents[1]
files = [root/p for p in ['.gitignore','Package.swift','README.md','CHANGELOG.md','outputs/MK870.html','outputs/MK870-plan.html','outputs/Keyboard-Show.html','outputs/验收记录.md']]
for folder in ['Resources','Sources','Tests','docs','scripts']:
    files += list((root/folder).rglob('*'))
with ZipFile(root/'outputs/Keyboard-Show-source.zip','w',compression=ZIP_DEFLATED,compresslevel=7) as z:
    for p in sorted(files):
        if not p.is_file() or p.is_symlink() or p.name.startswith('.DS_') or '__pycache__' in p.parts:continue
        name = 'keyboard_show/'+str(p.relative_to(root))
        z.write(p,name)
    print('Packaged',len(z.namelist()),'files')
