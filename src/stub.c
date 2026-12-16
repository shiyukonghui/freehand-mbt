#include <time.h>
#include <stdint.h>

int32_t fh_local_hms(double sec) {
  time_t t = (time_t)sec;
  struct tm tmv;
#ifdef _WIN32
  if (localtime_s(&tmv, &t) != 0) return -1;
#else
  if (localtime_r(&t, &tmv) == NULL) return -1;
#endif
  return (int32_t)(tmv.tm_hour * 10000 + tmv.tm_min * 100 + tmv.tm_sec);
}
