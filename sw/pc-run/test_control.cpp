// Host unit tests for control.cpp:  make test
#include "control.h"

#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

using namespace pc;

static int failures = 0;

static void expect(const char *what, bool ok)
{
	if (!ok) {
		failures++;
		printf("FAIL %s\n", what);
	}
}

static void service(ControlServer &srv, std::vector<int> &joined,
		    std::vector<ControlServer::Message> &msgs)
{
	// The kernel delivers locally at once; a few rounds are plenty
	for (int i = 0; i < 10; i++) {
		srv.service(joined, msgs);
		usleep(1000);
	}
}

int main()
{
	using W = std::vector<std::string>;
	expect("split plain", split_words("insert fd0 /a/b.img") == W{ "insert", "fd0", "/a/b.img" });
	expect("split quoted", split_words("insert  fd1 \"/a b/c.img\" ro\r") ==
				       W{ "insert", "fd1", "/a b/c.img", "ro" });
	expect("split empty", split_words("  ").empty());
	expect("quote plain", quote_word("/a/b.img") == "/a/b.img");
	expect("quote space", quote_word("/a b") == "\"/a b\"");
	expect("quote round trip", split_words("x " + quote_word("my disk.img"))[1] == "my disk.img");

	char path[] = "/tmp/test_control.XXXXXX";
	if (!mkdtemp(path)) {
		perror("mkdtemp");
		return 1;
	}
	std::string sock = std::string(path) + "/sock";
	{
		ControlServer srv;
		std::string err;
		expect("listen", srv.listen(sock, err));

		int c = socket(AF_UNIX, SOCK_STREAM, 0);
		sockaddr_un addr = {};
		addr.sun_family = AF_UNIX;
		strcpy(addr.sun_path, sock.c_str());
		expect("connect", connect(c, reinterpret_cast<sockaddr *>(&addr), sizeof(addr)) == 0);

		std::vector<int> joined;
		std::vector<ControlServer::Message> msgs;
		const char *req = "state\nmenu 1\npart";
		expect("send", write(c, req, strlen(req)) == ssize_t(strlen(req)));
		service(srv, joined, msgs);
		expect("joined", joined.size() == 1 && srv.has_clients());
		expect("two lines", msgs.size() == 2 && msgs[0].line == "state" && msgs[1].line == "menu 1");

		msgs.clear();
		expect("send rest", write(c, "ial\n", 4) == 4);
		service(srv, joined, msgs);
		expect("line completed", msgs.size() == 1 && msgs[0].line == "partial");

		srv.broadcast("menu 0");
		char buf[64] = {};
		ssize_t n = read(c, buf, sizeof(buf) - 1);
		expect("broadcast", n == 7 && std::string(buf) == "menu 0\n");

		close(c);
		service(srv, joined, msgs);
		expect("hung up", !srv.has_clients());

		// The client (pc-run --send) in a child: state lines first, then
		// the answer
		pid_t pid = fork();
		if (pid == 0) {
			std::string answer, e;
			bool ok = control_send(sock, "reset", answer, e);
			_exit(ok && answer == "ok" ? 0 : 1);
		}
		msgs.clear();
		joined.clear();
		for (int i = 0; i < 1000 && msgs.empty(); i++) {
			srv.service(joined, msgs);
			usleep(1000);
		}
		expect("client command", msgs.size() == 1 && msgs[0].line == "reset");
		if (!msgs.empty()) {
			srv.send(msgs[0].client, "menu 0");
			srv.send(msgs[0].client, "ok");
		}
		int status = 0;
		waitpid(pid, &status, 0);
		expect("client answer", WIFEXITED(status) && WEXITSTATUS(status) == 0);
		std::string answer;
		expect("client no server", !control_send(std::string(path) + "/none", "x", answer, err));
	}
	expect("socket removed", access(sock.c_str(), F_OK) != 0);
	rmdir(path);

	if (failures)
		return 1;
	printf("PASS\n");
	return 0;
}
