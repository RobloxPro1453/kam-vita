unit cwstring;
{ PS Vita: no libc iconv. The UTF-8 string manager lives in port/rt/vitart.pas;
  this empty unit satisfies "uses cwstring" in *nix code paths (LazUTF8).
  SPDX-License-Identifier: AGPL-3.0-or-later }

interface

implementation

end.
