// Two ranks must share an MPI world, exchange data, and land on the requested hosts.
#include <mpi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// Report only a bounded MPI version and selected shared library basenames.
// Neither a mapping nor a provider name identifies the actual data path.
static void report_libraries(int rank) {
#if MPI_VERSION >= 3
    char version[MPI_MAX_LIBRARY_VERSION_STRING];
    int len;
    MPI_Get_library_version(version, &len);
    version[strcspn(version, "\r\n")] = '\0';
    printf("MPI_LIBRARY rank=%d version=%.160s\n", rank, version);
#else
    printf("MPI_LIBRARY rank=%d version=unavailable\n", rank);
#endif
    const char *mapped = "unavailable";
#ifdef __linux__
    static const char *prefixes[] = {
        "libmpi", "libmpich", "libpmi", "libpals", "libopen-pal", "libopen-rte",
        "libfabric", "libcxi", "libibverbs", "librdmacm", "libmlx", "libxpmem",
        "libucp", "libucs", "libuct", "libucm", "mca_btl_", "mca_mtl_", "mca_pml_"
    };
    char line[8192], list[768] = ",";
    FILE *maps = fopen("/proc/self/maps", "r");
    if (maps) {
        while (fgets(line, sizeof line, maps)) {
            char *name = strrchr(line, '/');
            if (!name) continue;
            name++;
            name[strcspn(name, " \t\r\n")] = '\0';
            if (!strstr(name, ".so") || strlen(name) > 100) continue;
            int selected = strstr(name, "-fi.so") != NULL;
            for (size_t i = 0; i < sizeof prefixes / sizeof prefixes[0]; i++)
                if (!strncmp(name, prefixes[i], strlen(prefixes[i]))) selected = 1;
            if (!selected) continue;
            char token[104];
            snprintf(token, sizeof token, ",%s,", name);
            if (!strstr(list, token) && strlen(list) + strlen(token) <= sizeof list)
                strcat(list, token + 1);
        }
        fclose(maps);
        list[strlen(list) - 1] = '\0';
        mapped = list[0] ? list + 1 : "none";
    }
#endif
    printf("MPI_MAPPED rank=%d libraries=%s\n", rank, mapped);
}

// One message and its echo at a time. Rank zero uses its own clock;
// host clocks need not be synchronized.
static double ping_pong(int rank, unsigned char *buffer, int bytes, int warmup,
                        int rounds, int *ok) {
    double start = 0;
    memset(buffer, rank ? 0 : 0x5a, bytes);
    for (int i = -warmup; i < rounds; i++) {
        if (i == 0) {
            MPI_Barrier(MPI_COMM_WORLD);
            start = MPI_Wtime();
        }
        if (!rank) {
            buffer[0] = (unsigned char)i;
            MPI_Send(buffer, bytes, MPI_BYTE, 1, 21, MPI_COMM_WORLD);
            MPI_Recv(buffer, bytes, MPI_BYTE, 1, 22, MPI_COMM_WORLD, MPI_STATUS_IGNORE);
        } else {
            MPI_Recv(buffer, bytes, MPI_BYTE, 0, 21, MPI_COMM_WORLD, MPI_STATUS_IGNORE);
            MPI_Send(buffer, bytes, MPI_BYTE, 0, 22, MPI_COMM_WORLD);
        }
        if (buffer[0] != (unsigned char)i) *ok = 0;
    }
    double elapsed = MPI_Wtime() - start;
    for (int i = 1; i < bytes; i++)
        if (buffer[i] != 0x5a) *ok = 0;
    return elapsed;
}

static int measure(int rank) {
    enum { small = 8, large = 1024 * 1024, short_count = 1000, long_count = 32 };
    unsigned char *buffer = malloc(large);
    int ok = buffer != NULL, both;
    MPI_Allreduce(&ok, &both, 1, MPI_INT, MPI_MIN, MPI_COMM_WORLD);
    if (both) {
        double a = ping_pong(rank, buffer, small, 32, short_count, &ok);
        double b = ping_pong(rank, buffer, large, 4, long_count, &ok);
        if (!rank && (a <= 0 || b <= 0)) ok = 0;
        MPI_Allreduce(&ok, &both, 1, MPI_INT, MPI_MIN, MPI_COMM_WORLD);
        report_libraries(rank);
        if (!rank && both)
            printf("MPI_TIMING=PASS latency_us=%.6f throughput_mib_s=%.3f "
                   "latency_bytes=%d bulk_bytes=%d latency_iterations=%d bulk_iterations=%d\n",
                   a * 1e6 / (2 * short_count), 2.0 * long_count * large / (1024 * 1024 * b),
                   small, large, short_count, long_count);
    }
    free(buffer);
    return both;
}

int main(int argc, char **argv) {
    int rank, size, sum, received, ok, all_ok;
    char host[256] = {0}, hosts[2][256] = {{0}};
    if (argc != 3 || (strcmp(argv[1], "1") && strcmp(argv[1], "2"))) {
        fprintf(stderr, "Expected node count (1 or 2) and host name\n");
        return 2;
    }
    int expected = atoi(argv[1]);
    if (gethostname(host, sizeof host - 1)) {
        perror("gethostname");
        return 2;
    }
    host[strcspn(host, ".")] = '\0';
    int host_matches = !strcmp(argv[2], "@native") || !strcmp(host, argv[2]);
    const char *setting = getenv("AP_MPI_TIMING");
    int timing = setting && !strcmp(setting, "1");
    MPI_Init(&argc, &argv);
    MPI_Comm_size(MPI_COMM_WORLD, &size);
    MPI_Comm_rank(MPI_COMM_WORLD, &rank);
    if (size != 2) {
        fprintf(stderr, "Expected two connected ranks, found %d on %s\n", size, host);
        MPI_Abort(MPI_COMM_WORLD, 3);
        return 3;
    }
    int peer = 1 - rank, value = rank + 1;
    MPI_Sendrecv(&value, 1, MPI_INT, peer, 17, &received, 1, MPI_INT,
                 peer, 17, MPI_COMM_WORLD, MPI_STATUS_IGNORE);
    MPI_Allreduce(&value, &sum, 1, MPI_INT, MPI_SUM, MPI_COMM_WORLD);
    MPI_Allgather(host, sizeof host, MPI_CHAR, hosts, sizeof host, MPI_CHAR, MPI_COMM_WORLD);
    int unique = 1 + (strcmp(hosts[0], hosts[1]) != 0);
    ok = (host_matches && getuid() != 0 && received == peer + 1 && sum == 3 && unique == expected);
    // Agree on timing before any rank enters the point-to-point loop.
    int votes[2] = {ok, timing}, totals[2];
    MPI_Allreduce(votes, totals, 2, MPI_INT, MPI_SUM, MPI_COMM_WORLD);
    all_ok = totals[0] == 2;
    printf("rank=%d world=%d host=%s uid=%lu sent=%d received=%d\n",
           rank, size, host, (unsigned long)getuid(), value, received);
    if (!rank) {
        printf("MPI_RESULT=%s expected_nodes=%d actual_nodes=%d hosts=%s,%s sum=%d\n",
               all_ok ? "PASS" : "FAIL", expected, unique, hosts[0], hosts[1], sum);
    }
    if (totals[1] && (!all_ok || totals[1] != 2 || !measure(rank))) {
        if (!rank) fprintf(stderr, "MPI_TIMING=FAIL check placement, environment and payload\n");
        all_ok = 0;
    }
    MPI_Finalize();
    return all_ok ? 0 : 4;
}
