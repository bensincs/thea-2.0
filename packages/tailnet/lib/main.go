// The same machine-in-a-program for Thea's apps. Requests are read by polling calls instead of a local proxy port,
// so no other app can borrow the connection and iOS has no socket to close while the app sleeps.
package main

/*
#include <stdlib.h>
#include <stdint.h>
*/
import "C"

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"sync"
	"time"
	"unsafe"

	"thea/tailnet/node"
)

type exchange struct {
	body   io.ReadCloser
	cancel context.CancelFunc
	idle   *time.Timer
	wait   time.Duration
}

var (
	mu      sync.Mutex
	machine *node.Node
	client  *http.Client
	open    = map[C.int]*exchange{}
	next    C.int
)

func current() (*node.Node, *http.Client) { mu.Lock(); defer mu.Unlock(); return machine, client }

func reply(value any) *C.char { data, _ := json.Marshal(value); return C.CString(string(data)) }

//export TheaNetStart
func TheaNetStart(dir, name *C.char) *C.char {
	mu.Lock()
	defer mu.Unlock()
	if machine == nil {
		started, err := node.Start(C.GoString(dir), C.GoString(name), "")
		if err != nil {
			return reply(node.Status{State: "stopped", Message: "Tailscale could not start."})
		}
		machine, client = started, started.Server.HTTPClient()
	}
	return reply(node.Status{State: "starting"})
}

//export TheaNetStatus
func TheaNetStatus() *C.char {
	if n, _ := current(); n != nil {
		return reply(n.Status())
	}
	return reply(node.Status{State: "stopped"})
}

//export TheaNetWake
func TheaNetWake() {
	if n, c := current(); n != nil {
		c.CloseIdleConnections()
		n.Wake()
	}
}

//export TheaNetSignOut
func TheaNetSignOut() {
	mu.Lock()
	n := machine
	machine, client = nil, nil
	mu.Unlock()
	if n != nil {
		n.SignOut()
		n.Server.Close()
	}
}

// TheaNetOpen sends a request and waits for its headers. Afterwards any wait longer than waitMs ends it.
//
//export TheaNetOpen
func TheaNetOpen(method, address, headers *C.char, body unsafe.Pointer, length C.int, waitMs C.int, info **C.char) C.int {
	fail := func(message string) C.int { *info = reply(map[string]any{"error": message}); return -1 }
	_, c := current()
	if c == nil {
		return fail("Tailscale is not connected.")
	}
	ctx, cancel := context.WithCancel(context.Background())
	wait := time.Duration(waitMs) * time.Millisecond
	idle := time.AfterFunc(wait, cancel)
	request, err := http.NewRequestWithContext(ctx, C.GoString(method), C.GoString(address), bytes.NewReader(C.GoBytes(body, length)))
	if err != nil {
		cancel()
		return fail("That address is not valid.")
	}
	var wanted map[string]string
	json.Unmarshal([]byte(C.GoString(headers)), &wanted)
	for key, value := range wanted {
		request.Header.Set(key, value)
	}
	response, err := c.Do(request)
	if err != nil {
		idle.Stop()
		timedOut := ctx.Err() != nil
		cancel()
		if timedOut {
			return fail("The request timed out.")
		}
		return fail("Thea's server did not answer over Tailscale.")
	}
	idle.Reset(wait)
	got := map[string]string{}
	for key := range response.Header {
		got[key] = response.Header.Get(key)
	}
	mu.Lock()
	next++
	id := next
	open[id] = &exchange{body: response.Body, cancel: cancel, idle: idle, wait: wait}
	mu.Unlock()
	*info = reply(map[string]any{"status": response.StatusCode, "headers": got})
	return id
}

// TheaNetRead waits for more of the body: bytes read, 0 at the end, -1 if it failed.
//
//export TheaNetRead
func TheaNetRead(id C.int, into unsafe.Pointer, size C.int) C.int {
	mu.Lock()
	e := open[id]
	mu.Unlock()
	if e == nil {
		return -1
	}
	n, err := e.body.Read(unsafe.Slice((*byte)(into), int(size)))
	if n > 0 {
		e.idle.Reset(e.wait)
		return C.int(n)
	}
	if err == io.EOF {
		return 0
	}
	return -1
}

//export TheaNetClose
func TheaNetClose(id C.int) {
	mu.Lock()
	e := open[id]
	delete(open, id)
	mu.Unlock()
	if e != nil {
		e.idle.Stop()
		e.cancel()
		e.body.Close()
	}
}

//export TheaNetFree
func TheaNetFree(text *C.char) { C.free(unsafe.Pointer(text)) }

func main() {}
