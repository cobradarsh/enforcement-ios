# Other people's work in Enforcement

The app's own code is in this repository. Two libraries are built from their unchanged official sources by
`tools/libs.sh` (pinned versions, checked by SHA-256) and linked into the app:

| Library | Version | What for | Licence | Source |
| --- | --- | --- | --- | --- |
| DjVuLibre | 3.5.30 | DjVu books | GNU GPL, version 2 or later | https://sourceforge.net/projects/djvu/files/DjVuLibre/ |
| CHMLib | 0.40, commit 2bef8d063ec7d88a8de6fd9f0513ea42ac0fa21f | compiled help books (CHM) | GNU LGPL, version 2.1 or later | https://github.com/jedwing/CHMLib |

- Because DjVuLibre is under the GPL, an app built from this repository may be passed on only under the terms of the
  GPL (version 2 or later). Its text: https://www.gnu.org/licenses/old-licenses/gpl-2.0.html (also `COPYING` in the
  source archive). DjVuLibre is copyright Leon Bottou, Yann Le Cun, AT&T, LizardTech and others; see its `COPYRIGHT`.
- CHMLib is copyright Jed Wing. The text of its licence: https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html
  (also `COPYING` in its source). `tools/libs.sh` adds size checks to `chm_lib.c` before compiling it, so that a
  damaged file fails instead of writing outside its memory or never ending; the changes are written out there.
- RAR, 7z and TAR files are read by libarchive, which is part of iOS and macOS and is not included here.

To build with other versions of the libraries, change the pinned versions in `tools/libs.sh` and run `build.sh`.
