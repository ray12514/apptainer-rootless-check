// Two ranks must share an MPI world, exchange data, and land on the requested hosts.
#include <mpi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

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
    int host_matches = !strcmp(host, argv[2]);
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
    MPI_Allreduce(&ok, &all_ok, 1, MPI_INT, MPI_MIN, MPI_COMM_WORLD);
    printf("rank=%d world=%d host=%s uid=%lu sent=%d received=%d\n",
           rank, size, host, (unsigned long)getuid(), value, received);
    if (!rank) {
        printf("MPI_RESULT=%s expected_nodes=%d actual_nodes=%d hosts=%s,%s sum=%d\n",
               all_ok ? "PASS" : "FAIL", expected, unique, hosts[0], hosts[1], sum);
    }
    MPI_Finalize();
    return all_ok ? 0 : 4;
}
