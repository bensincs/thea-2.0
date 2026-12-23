// thea-tunnel puts Thea's server on a Tailscale network by itself. It reports its state as JSON lines and stops with its parent.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"time"

	"thea/tailnet/node"
)

func main() {
	dir, name, target := flag.String("dir", "", "private state directory"), flag.String("name", "thea", "machine name"), flag.String("target", "", "Thea's local address")
	flag.Parse()
	log.SetOutput(io.Discard)
	last := ""
	report := func(status node.Status) {
		status.Servers = nil
		if line, _ := json.Marshal(status); string(line) != last {
			last = string(line)
			fmt.Println(last)
		}
	}
	to, err := url.Parse(*target)
	if err != nil || to.Hostname() != "127.0.0.1" || *dir == "" {
		report(node.Status{State: "stopped", Message: "The tunnel was started incorrectly."})
		os.Exit(2)
	}
	go func() { io.Copy(io.Discard, os.Stdin); os.Exit(0) }()
	key := os.Getenv("THEA_TAILSCALE_AUTHKEY")
	os.Unsetenv("THEA_TAILSCALE_AUTHKEY")
	machine, err := node.Start(*dir, *name, key)
	if err != nil {
		report(node.Status{State: "stopped", Message: "Tailscale could not start."})
		os.Exit(1)
	}
	defer machine.Server.Close()
	proxy := &httputil.ReverseProxy{
		// Thea checks the name she was reached by, and streams events.
		Rewrite:       func(r *httputil.ProxyRequest) { r.SetURL(to); r.Out.Host = r.In.Host },
		FlushInterval: -1,
		ErrorHandler:  func(w http.ResponseWriter, _ *http.Request, _ error) { w.WriteHeader(http.StatusBadGateway) },
	}
	serving := false
	for {
		status := machine.Status()
		if status.State == "running" && !serving {
			// Only this network can reach the listener. It is never public.
			// The first certificate can take most of a minute. Fetch it before anyone is told she is ready.
			err := machine.Prepare(status.Address)
			var listener net.Listener
			if err == nil {
				listener, err = machine.Server.ListenTLS("tcp", ":443")
			}
			if err != nil {
				status = node.Status{State: "https", Address: status.Address, Message: "Turn on MagicDNS and HTTPS certificates in the Tailscale admin console, under DNS."}
			} else {
				serving = true
				go func() {
					err := (&http.Server{Handler: proxy, ReadHeaderTimeout: 20 * time.Second, ErrorLog: log.Default()}).Serve(listener)
					report(node.Status{State: "stopped", Message: err.Error()})
					os.Exit(1)
				}()
			}
		}
		report(status)
		time.Sleep(2 * time.Second)
	}
}
