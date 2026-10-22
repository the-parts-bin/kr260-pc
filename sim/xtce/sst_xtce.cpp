// Runs SingleStepTests (MOO format) on XTCE-Blue's cycle-exact 8088 (the
// golden model for M2), comparing every bus cycle and queue operation:
//
//   sst_xtce [-n N] [-g] FILE.MOO.gz|DIR ...
//
// -n: at most N tests per file; -g: the generated core instead of the
// interpreted one. Uses XTCE-Blue's own runner (cache/xtceblue).
#include <cstdlib>
#include <cstring>
#include <iostream>

#include "TestRunner.h"

int main(int argc, char **argv)
{
	CpuSelection selection;
	selection.execution = CpuExecution::Interpreted;
	selection.model = CpuModel::Intel8088;
	size_t max_tests = 0;
	TestRunner *runner = nullptr;
	int files = 0;
	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "-n") && i + 1 < argc) {
			max_tests = strtoul(argv[++i], nullptr, 0);
		} else if (!strcmp(argv[i], "-g")) {
			selection.execution = CpuExecution::Generated;
		} else {
			if (!runner)
				runner = new TestRunner(selection, "cycles");
			runner->addFiles(argv[i]);
			files++;
		}
	}
	if (!runner || !files) {
		std::cerr << "usage: sst_xtce [-n N] [-g] FILE.MOO.gz|DIR ...\n";
		return 2;
	}
	try {
		return runner->runAllTests(max_tests) ? 0 : 1;
	} catch (const std::exception &e) {
		std::cerr << "sst_xtce: " << e.what() << "\n";
		return 1;
	}
}
