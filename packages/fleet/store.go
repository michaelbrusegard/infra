package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"syscall"
)

var errBusy = errors.New("another fleet run holds the lock")

type Store struct{ Dir string }

func (s Store) path(name string) string { return filepath.Join(s.Dir, name) }

func flock(path string, how int) (*os.File, error) {
	f, err := os.OpenFile(path, os.O_RDWR|os.O_CREATE, 0o600)
	if err != nil {
		return nil, err
	}
	if err := syscall.Flock(int(f.Fd()), how); err != nil {
		_ = f.Close()
		if errors.Is(err, syscall.EWOULDBLOCK) {
			return nil, errBusy
		}
		return nil, fmt.Errorf("lock %s: %w", path, err)
	}
	return f, nil
}

func (s Store) init() error {
	return errors.Join(os.MkdirAll(s.path("logs"), 0o700), os.MkdirAll(s.path("gcroots"), 0o700))
}

func (s Store) TryRunLock() (func(), error) {
	if err := s.init(); err != nil {
		return nil, err
	}
	f, err := flock(s.path("run.lock"), syscall.LOCK_EX|syscall.LOCK_NB)
	if err != nil {
		return nil, err
	}
	return func() { _ = f.Close() }, nil
}

func readJSON(path string, v any) error {
	data, err := os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	if err := json.Unmarshal(data, v); err != nil {
		return fmt.Errorf("%s: %w", path, err)
	}
	return nil
}

func writeJSON(path string, v any) error {
	data, err := json.MarshalIndent(v, "", "  ")
	if err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), "."+filepath.Base(path)+".*")
	if err != nil {
		return err
	}
	defer func() { _ = os.Remove(tmp.Name()) }()
	_, err = tmp.Write(append(data, '\n'))
	if err = errors.Join(err, tmp.Chmod(0o644), tmp.Close()); err != nil {
		return err
	}
	return os.Rename(tmp.Name(), path)
}

func (s Store) Load() (Status, error) {
	st := Status{Hosts: []Host{}}
	err := readJSON(s.path("status.json"), &st)
	if st.Hosts == nil {
		st.Hosts = []Host{}
	}
	return st, err
}

func (s Store) Update(fn func(*Status) error) error {
	if err := s.init(); err != nil {
		return err
	}
	lock, err := flock(s.path("status.lock"), syscall.LOCK_EX)
	if err != nil {
		return err
	}
	defer func() { _ = lock.Close() }()
	st, err := s.Load()
	if err != nil {
		return err
	}
	if err := fn(&st); err != nil {
		return err
	}
	return writeJSON(s.path("status.json"), st)
}

func (s Store) Inventory() (map[string]Target, error) {
	inv := map[string]Target{}
	return inv, readJSON(s.path("inventory.json"), &inv)
}

func (s Store) SaveInventory(inv map[string]Target) error {
	return writeJSON(s.path("inventory.json"), inv)
}

func (s Store) Log(name string) (io.WriteCloser, error) {
	if err := s.init(); err != nil {
		return nil, err
	}
	return os.Create(s.path(filepath.Join("logs", name+".log")))
}

func (s Store) Root(name string) string { return s.path(filepath.Join("gcroots", name)) }

func (s Store) PruneRoots() error {
	return s.Update(func(st *Status) error {
		entries, err := os.ReadDir(s.path("gcroots"))
		if errors.Is(err, fs.ErrNotExist) {
			return nil
		}
		if err != nil {
			return err
		}
		for _, e := range entries {
			if h := st.host(e.Name()); h == nil || h.Plan == nil && !h.Run.active() {
				err = errors.Join(err, os.Remove(s.Root(e.Name())))
			}
		}
		return err
	})
}
