// 메모리 읽기 대역폭 측정 (STREAM read 유사)
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <omp.h>
int main(int argc,char**argv){
  size_t N = 1024ull*1024*1024/8;      // 1 GiB of doubles
  double *a = aligned_alloc(64, N*8);
  #pragma omp parallel for
  for (size_t i=0;i<N;i++) a[i]=1.0;
  double best=0;
  for (int it=0; it<5; it++){
    struct timespec t0,t1; clock_gettime(CLOCK_MONOTONIC,&t0);
    double s=0;
    #pragma omp parallel for reduction(+:s)
    for (size_t i=0;i<N;i++) s+=a[i];
    clock_gettime(CLOCK_MONOTONIC,&t1);
    double dt=(t1.tv_sec-t0.tv_sec)+(t1.tv_nsec-t0.tv_nsec)/1e9;
    double gbs = (N*8.0)/dt/1e9;
    if (gbs>best) best=gbs;
    if (s<0) printf("%f",s);
  }
  printf("읽기 대역폭 (8스레드): %.1f GB/s\n", best);
  return 0;
}
