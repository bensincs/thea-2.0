// Package node makes a program its own machine on a Tailscale network, so the device it runs on need not be on it.
package node

import (
	"context"
	"os"
	"strings"
	"sync"
	"time"

	"tailscale.com/envknob"
	"tailscale.com/ipn"
	"tailscale.com/tsnet"
)

type Status struct {
	State   string   `json:"state"` // starting, signin, approval, running, stopped
	URL     string   `json:"url,omitempty"`
	Address string   `json:"address,omitempty"`
	Account string   `json:"account,omitempty"`
	Servers []string `json:"servers,omitempty"`
	Message string   `json:"message,omitempty"`
}

type Node struct {
	mu     sync.Mutex
	Server *tsnet.Server
}

// AppPrefix marks Thea's own apps, which are never mistaken for her server.
const AppPrefix = "thea-app-"

func Start(dir, name, key string) (*Node, error) {
	// Keep this machine's connection logs out of Tailscale's cloud.
	envknob.SetNoLogsNoSupport()
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	if err := os.Chmod(dir, 0o700); err != nil {
		return nil, err
	}
	quiet := func(string, ...any) {}
	server := &tsnet.Server{Dir: dir, Hostname: name, AuthKey: key, Logf: quiet, UserLogf: quiet}
	if err := server.Start(); err != nil {
		return nil, err
	}
	n := &Node{Server: server}
	// Ask for a sign-in link at once when this machine is new.
	if client, err := server.LocalClient(); err == nil && key == "" {
		go func() {
			for range 60 {
				ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
				status, err := client.StatusWithoutPeers(ctx)
				if err == nil && status.BackendState == ipn.NeedsLogin.String() && status.AuthURL == "" {
					client.StartLoginInteractive(ctx)
				}
				cancel()
				if err == nil && (status.AuthURL != "" || status.BackendState == ipn.Running.String()) {
					return
				}
				time.Sleep(time.Second)
			}
		}()
	}
	return n, nil
}

func (n *Node) Status() Status {
	client, err := n.Server.LocalClient()
	if err != nil {
		return Status{State: "stopped", Message: "Tailscale could not start."}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	now, err := client.Status(ctx)
	if err != nil {
		return Status{State: "starting"}
	}
	out := Status{State: "starting"}
	switch now.BackendState {
	case ipn.NeedsLogin.String():
		out.State, out.URL = "signin", now.AuthURL
	case ipn.NeedsMachineAuth.String():
		out.State = "approval"
	case ipn.Running.String():
		out.State = "running"
	}
	if now.Self != nil {
		out.Address = strings.TrimSuffix(now.Self.DNSName, ".")
		if user, ok := now.User[now.Self.UserID]; ok {
			out.Account = user.LoginName
		}
	}
	if out.State == "running" {
		for _, peer := range now.Peer {
			name := strings.TrimSuffix(peer.DNSName, ".")
			if peer.Online && strings.HasPrefix(name, "thea") && !strings.HasPrefix(name, AppPrefix) {
				out.Servers = append(out.Servers, name)
			}
		}
	}
	return out
}

// Wake makes a phone notice at once that its network may have changed while it slept.
func (n *Node) Wake() {
	if monitor, ok := n.Server.Sys().NetMon.GetOK(); ok {
		monitor.InjectEvent()
	}
}

func (n *Node) SignOut() {
	if client, err := n.Server.LocalClient(); err == nil {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		client.Logout(ctx)
	}
}

// Prepare gets the certificate for this machine's address ahead of the first visitor.
func (n *Node) Prepare(address string) error {
	client, err := n.Server.LocalClient()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	_, _, err = client.CertPair(ctx, address)
	return err
}
