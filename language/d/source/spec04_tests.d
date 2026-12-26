module spec04_tests;

import spec04.run : runSpec04All;

int main(string[] args) {
    return runSpec04All(args.length > 1 ? args[1] : "");
}
