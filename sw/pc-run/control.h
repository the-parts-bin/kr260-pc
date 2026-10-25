// pc-run's control socket: a Unix stream socket carrying text lines, used
// by the on-screen menu (kr260-ui) and scripts (e.g. socat). Commands and
// the state lines sent back are listed in main.cpp.
#pragma once

#include <poll.h>

#include <string>
#include <vector>

namespace pc {

// Splits a command line into words; a word may be "quoted" to hold spaces
std::vector<std::string> split_words(const std::string &line);

// Quotes a word for split_words if it needs it
std::string quote_word(const std::string &w);

// The client side, for scripts (pc-run --send): connects to the socket at
// path, sends one command line and returns the answer ("ok" or "error
// MESSAGE"; the state lines sent on connecting are skipped). False and err
// set if the socket cannot be reached or closes first.
bool control_send(const std::string &path, const std::string &command, std::string &answer,
		  std::string &err);

class ControlServer {
public:
	~ControlServer();
	bool listen(const std::string &path, std::string &err);

	// The listening and client sockets, for poll()
	void add_pollfds(std::vector<pollfd> &pfds) const;

	struct Message {
		int client;             // file descriptor of the client
		std::string line;       // without the newline
	};
	// Accepts new clients (returned in `joined`) and collects the complete
	// lines received; clients that hung up are dropped
	void service(std::vector<int> &joined, std::vector<Message> &msgs);

	void send(int client, const std::string &line);
	void broadcast(const std::string &line);
	bool has_clients() const { return !clients_.empty(); }

private:
	struct Client {
		int fd;
		std::string in;
	};
	void drop(size_t i);

	int fd_ = -1;
	std::string path_;
	std::vector<Client> clients_;
};

}  // namespace pc
