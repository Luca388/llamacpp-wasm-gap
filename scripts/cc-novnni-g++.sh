#!/bin/sh
# g++ 래퍼: 인자 맨 뒤에 -mno-avxvnni 를 붙인다. GGML_NATIVE 의 -march=native 가 CMAKE_C_FLAGS 보다 뒤에 와서
# 플래그로는 AVX-VNNI 를 끌 수 없기 때문이다. 측정 때 쓴 것과 같다 (data/raw/residual/cc-novnni-g++.sh).
exec /usr/bin/g++ "$@" -mno-avxvnni
