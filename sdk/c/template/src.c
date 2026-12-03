#include <stdio.h>

int main(void) {
    int sum = 0;
    for (int value = 1; value <= 4; value++) {
        sum += value;
    }
    printf("soma %d\n", sum);
    return 0;
}
