package httpapi

import (
	"bytes"
	"encoding/json"
	"mime"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"testing"
	"time"

	"paste-anywhere/server/internal/storage"
)

func TestFileRoundTrip(t *testing.T) {
	db := filepath.Join(t.TempDir(), "files.db")
	s, err := storage.Open(db, 20, time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	user, invite, _ := s.CreateUser("source")
	other, invite2, _ := s.CreateUser("recipient")
	device, _, token, _ := s.Connect(invite, "upload")
	_, _, token2, _ := s.Connect(invite2, "receive")
	text, err := s.CreateEntry(device, user.ID, "你好")
	if err != nil || text.Size != 6 {
		t.Fatal(text, err)
	}
	s.Close()
	s, err = storage.Open(db, 20, time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	api := New(s, 1024, 4096)
	api.MaxFile = 4
	handler := api.Handler()
	request := func(method, path, credential, name string, data []byte, status int) *httptest.ResponseRecorder {
		t.Helper()
		r := httptest.NewRequest(method, path, bytes.NewReader(data))
		r.Header.Set("Authorization", "Bearer "+credential)
		r.Header.Set("Content-Type", "application/octet-stream")
		r.Header.Set("X-Paste-Filename", name)
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		if w.Code != status {
			t.Fatalf("%s: %d %s", path, w.Code, w.Body)
		}
		return w
	}
	w := request("GET", "/v1/entries/"+text.ID, token, "", nil, 200)
	if !bytes.Contains(w.Body.Bytes(), []byte(`"size":6`)) {
		t.Fatal(w.Body)
	}
	for _, name := range []string{"", "..%2Fbad", "%5Cbad", "%FF", "%0Abad", "%zz"} {
		request("POST", "/v1/entries", token, name, nil, 400)
	}
	request("POST", "/v1/entries", token, "big", make([]byte, 5), 413)
	const name = "文 件+%.zip"
	for _, data := range [][]byte{{}, {0, 1, 2, 255}} {
		w := request("POST", "/v1/entries", token, url.PathEscape(name), data, 201)
		var e storage.Entry
		if err := json.Unmarshal(w.Body.Bytes(), &e); err != nil || e.Kind != "file" || e.Size != int64(len(data)) || e.Attachment == nil || e.Attachment.Name != name || e.Size != e.Attachment.Size {
			t.Fatal(w.Body, err)
		}
		request("GET", "/v1/entries/"+e.ID+"/content", token2, "", nil, 404)
		copy, err := s.Forward(device, e.ID, other.ID)
		if err != nil || copy.Kind != "file" || copy.Attachment.ID != e.Attachment.ID {
			t.Fatal(copy, err)
		}
		if _, err = s.ClearClipboard(device); err != nil {
			t.Fatal(err)
		}
		if err = s.Cleanup(); err != nil {
			t.Fatal(err)
		}
		w = request("GET", "/v1/entries/"+copy.ID+"/content", token2, "", nil, 200)
		disposition, params, err := mime.ParseMediaType(w.Header().Get("Content-Disposition"))
		if err != nil || disposition != "attachment" || params["filename"] != name || !bytes.Equal(data, w.Body.Bytes()) {
			t.Fatal(w.Header(), w.Body, err)
		}
	}
}
