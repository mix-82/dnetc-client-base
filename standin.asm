; Stand-ins with the same stack use as the AVX-512 core's Windows prologue, for CPUs without AVX-512.
; frame_bad:  sub rsp, 6968, then the first write is at [rsp] (the lowest address), as r72-avx512z.asm does.
; frame_good: the same frame, reached a page at a time with a touch per page, as r72-avx2m.asm does.

section .text
BITS 64

[GLOBAL frame_bad]
[GLOBAL frame_good]

%define FRAME 6968

frame_bad:
    sub     rsp, FRAME
    vmovdqa [rsp], xmm6
    vmovdqa xmm6, [rsp]
    add     rsp, FRAME
    xor     eax, eax
    ret

frame_good:
%rep FRAME / 4096
    sub     rsp, 4096
    test    [rsp], eax
%endrep
    sub     rsp, FRAME % 4096
    vmovdqa [rsp], xmm6
    vmovdqa xmm6, [rsp]
    add     rsp, FRAME
    xor     eax, eax
    ret
