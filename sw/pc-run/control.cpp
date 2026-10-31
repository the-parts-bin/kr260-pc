#include "control.h"

#include <fcntl.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#include <cerrno>
#include <cstring>

namespace pc {

std::vector<std::string> split_words(const std::string &line)
{
	std::vector<std::string> words;
	size_t i = 0;
	while (i < line.size()) {
		if (line[i] == ' ' || line[i] == '\t' || line[i] == '\r') {
			i++;
			continue;
		}
		std::string w;
		if (line[i] == '"') {
			size_t end = line.find('"', i + 1);
			if (end == std::string::npos)
				end = line.size();
			w = line.substr(i + 1, end - i - 1);
			i = end + 1;
		} else {
			while (i < line.size() && line[i] != ' ' && line[i] != '\t' && line[i] != '\r')
				w += line[i++];
		}
		words.push_back(w);
	}
	return words;
}

std::string quote_word(const std::string &w)
{
	if (!w.empty() && w.find_first_of(" \t\"") == std::string::npos)
		return w;
	return '"' + w + '"';
}

bool control_send(const std::string &path, const std::string &command, std::string &answer,
		  std::string &err)
{
	int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	if (fd < 0) {
		err = strerror(errno);
		return false;
	}
	sockaddr_un a = {};
	a.sun_family = AF_UNIX;
	strncpy(a.sun_path, path.c_str(), sizeof(a.sun_path) - 1);
	if (connect(fd, reinterpret_cast<sockaddr *>(&a), sizeof(a)) < 0) {
		err = path + ": " + strerror(errno);
		close(fd);
		return false;
	}
	std::string out = command + "\n";
	if (write(fd, out.data(), out.size()) != ssize_t(out.size())) {
		err = strerror(errno);
		close(fd);
		return false;
	}
	std::string in;
	char buf[256];
	for (;;) {
		size_t nl;
		while ((nl = in.find('\n')) != std::string::npos) {
			std::string line = in.substr(0, nl);
			in.erase(0, nl + 1);
			if (line == "ok" || line.rfind("ok ", 0) == 0 || line.rfind("error", 0) == 0) {
				answer = line;
				close(fd);
				return true;
			}
		}
		ssize_t n = read(fd, buf, sizeof(buf));
		if (n <= 0) {
			err = "connection closed";
			close(fd);
			return false;
		}
		in.append(buf, size_t(n));
	}
}

ControlServer::~ControlServer()
{
	for (const Client &c : clients_)
		close(c.fd);
	if (fd_ >= 0) {
		close(fd_);
		unlink(path_.c_str());
	}
}

bool ControlServer::listen(const std::string &path, std::string &err)
{
	sockaddr_un addr = {};
	addr.sun_family = AF_UNIX;
	if (path.size() >= sizeof(addr.sun_path)) {
		err = path + ": path too long";
		return false;
	}
	strcpy(addr.sun_path, path.c_str());
	fd_ = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
	if (fd_ < 0) {
		err = std::string("socket: ") + strerror(errno);
		return false;
	}
	unlink(path.c_str());   // left over from an earlier run
	if (bind(fd_, reinterpret_cast<sockaddr *>(&addr), sizeof(addr)) < 0 ||
	    ::listen(fd_, 4) < 0) {
		err = path + ": " + strerror(errno);
		close(fd_);
		fd_ = -1;
		return false;
	}
	path_ = path;
	return true;
}

void ControlServer::add_pollfds(std::vector<pollfd> &pfds) const
{
	if (fd_ >= 0)
		pfds.push_back({ fd_, POLLIN, 0 });
	for (const Client &c : clients_)
		pfds.push_back({ c.fd, POLLIN, 0 });
}

void ControlServer::service(std::vector<int> &joined, std::vector<Message> &msgs)
{
	if (fd_ < 0)
		return;
	for (int c; (c = accept4(fd_, nullptr, nullptr, SOCK_NONBLOCK | SOCK_CLOEXEC)) >= 0;) {
		clients_.push_back({ c, {} });
		joined.push_back(c);
	}
	for (size_t i = 0; i < clients_.size(); i++) {
		char buf[512];
		ssize_t n;
		bool gone = false;
		while ((n = read(clients_[i].fd, buf, sizeof(buf))) > 0)
			clients_[i].in.append(buf, n);
		if (n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR))
			gone = true;
		std::string &in = clients_[i].in;
		for (size_t nl; (nl = in.find('\n')) != std::string::npos;) {
			msgs.push_back({ clients_[i].fd, in.substr(0, nl) });
			in.erase(0, nl + 1);
		}
		if (in.size() > 4096)      // no newline in sight: not a client
			gone = true;
		if (gone)
			drop(i--);
	}
}

void ControlServer::send(int client, const std::string &line)
{
	std::string s = line + '\n';
	// Clients read promptly and lines are short; one that doesn't keep up
	// loses lines rather than stalling the machine
	if (::send(client, s.data(), s.size(), MSG_NOSIGNAL | MSG_DONTWAIT) < 0 && errno != EAGAIN)
		for (size_t i = 0; i < clients_.size(); i++)
			if (clients_[i].fd == client)
				drop(i);
}

void ControlServer::broadcast(const std::string &line)
{
	std::vector<int> fds;
	for (const Client &c : clients_)
		fds.push_back(c.fd);
	for (int fd : fds)
		send(fd, line);
}

void ControlServer::drop(size_t i)
{
	close(clients_[i].fd);
	clients_.erase(clients_.begin() + i);
}

}  // namespace pc
