package arriserver

import (
	"bytes"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"slices"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

// The app definition schema version this server writes
const SchemaVersion = "0.1.0"

type procedureDefinition struct {
	Kind            arri.RpcKind `json:"kind"`
	Input           string       `json:"input,omitempty"`
	Output          string       `json:"output,omitempty"`
	Description     string       `json:"description,omitempty"`
	IsDeprecated    bool         `json:"isDeprecated,omitempty"`
	DeprecatedNote  string       `json:"deprecatedNote,omitempty"`
	DeprecatedSince string       `json:"deprecatedSince,omitempty"`
	HttpPath        string       `json:"httpPath,omitempty"`
}

type infoDefinition struct {
	Title       string `json:"title,omitempty"`
	Description string `json:"description,omitempty"`
	Version     string `json:"version,omitempty"`
}

// AppDefinition describes every registered procedure and the types they use, as JSON. This is what
// client generators read and what arri.describe returns. Built-in arri.* procedures are not
// included.
//
// Each procedure's httpPath comes from the app's first [HttpAdapter]. Without one it's left out.
func (app *App[T]) AppDefinition() ([]byte, error) {
	app.mu.RLock()
	procedures := slices.Clone(app.procedures)
	extra := slices.Clone(app.definitions)
	transports := slices.Clone(app.transports)
	app.mu.RUnlock()

	var httpAdapter *HttpAdapter
	for _, t := range transports {
		if h, ok := t.(*HttpAdapter); ok {
			httpAdapter = h
			break
		}
	}

	var buf bytes.Buffer
	buf.WriteString(`{"schemaVersion":`)
	writeJson(&buf, SchemaVersion)
	if app.info != (AppInfo{}) {
		buf.WriteString(`,"info":`)
		writeJson(&buf, infoDefinition(app.info))
	}

	buf.WriteString(`,"transports":{`)
	written := []string{}
	for _, t := range transports {
		// like httpPath, the first adapter with a name wins
		if slices.Contains(written, t.Name()) {
			continue
		}
		if len(written) > 0 {
			buf.WriteByte(',')
		}
		written = append(written, t.Name())
		writeJson(&buf, t.Name())
		buf.WriteByte(':')
		entry := map[string]any{}
		for key, value := range t.Describe() {
			entry[key] = value
		}
		entry["supportedKinds"] = t.SupportedKinds()
		writeJson(&buf, entry)
	}
	buf.WriteString(`}`)

	type namedDef struct {
		name string
		def  *arri.TypeDef
	}
	definitions := []namedDef{}
	addDefinition := func(name string, def *arri.TypeDef) {
		for i, existing := range definitions {
			if existing.name == name {
				definitions[i].def = def
				return
			}
		}
		definitions = append(definitions, namedDef{name, def})
	}

	buf.WriteString(`,"procedures":{`)
	for i, p := range procedures {
		if i > 0 {
			buf.WriteByte(',')
		}
		if p.inputDef != nil {
			addDefinition(p.inputName, p.inputDef)
		}
		if p.outputDef != nil {
			addDefinition(p.outputName, p.outputDef)
		}
		def := procedureDefinition{
			Kind:            p.kind,
			Input:           p.inputName,
			Output:          p.outputName,
			Description:     p.description,
			IsDeprecated:    p.isDeprecated,
			DeprecatedNote:  p.deprecatedNote,
			DeprecatedSince: p.deprecatedSince,
		}
		if httpAdapter != nil {
			def.HttpPath = httpAdapter.HttpPath(p.name)
		}
		writeJson(&buf, p.name)
		buf.WriteByte(':')
		writeJson(&buf, def)
	}
	buf.WriteString(`}`)

	for _, d := range extra {
		addDefinition(d.name, d.def)
	}
	buf.WriteString(`,"definitions":{`)
	for i, d := range definitions {
		if i > 0 {
			buf.WriteByte(',')
		}
		writeJson(&buf, d.name)
		buf.WriteByte(':')
		encoded, err := arri.EncodeJSON(*d.def, arri.EncodingOptions{})
		if err != nil {
			return nil, fmt.Errorf("arri: cannot encode the definition of %q: %w", d.name, err)
		}
		buf.Write(encoded)
	}
	buf.WriteString(`}}`)
	return buf.Bytes(), nil
}

func writeJson(buf *bytes.Buffer, value any) {
	encoded, err := json.Marshal(value)
	if err != nil {
		panic(err)
	}
	buf.Write(encoded)
}

func (app *App[T]) registerBuiltIns(discovery bool) {
	describe := &procedure[T]{
		name:        "arri.describe",
		kind:        arri.KindUnary,
		description: "Returns the app definition",
		encoding:    app.encoding,
	}
	describe.run = func(e *execution[T]) error {
		if !discovery {
			return arri.NewError(arri.CodeUnimplemented, "discovery is turned off on this server, so it does not serve its app definition")
		}
		def, err := app.AppDefinition()
		if err != nil {
			return err
		}
		e.output = def
		return nil
	}
	describe.decodeItem = func([]byte) (any, *arri.Error) { return nil, nil }
	describe.encodeItem = func(any) ([]byte, error) { return nil, nil }
	app.builtIns[describe.name] = describe
}

// HandleCli handles the arguments the Arri CLI runs a Go server with:
//
//   - `<server> def --output <file>` writes the app definition to file. handled is true: the
//     program should exit.
//   - `<server> --def-out=<file>` writes the app definition to file, then the program continues
//     and starts serving (used by `arri dev`).
//
// Call it in main() after registering every procedure and transport:
//
//	if handled, err := arriserver.HandleCli(app, os.Args[1:]); handled || err != nil {
//		if err != nil {
//			log.Fatal(err)
//		}
//		return
//	}
func HandleCli[T any](app *App[T], args []string) (handled bool, err error) {
	if len(args) > 0 && (args[0] == "def" || args[0] == "definition") {
		flags := flag.NewFlagSet("def", flag.ContinueOnError)
		output := flags.String("output", "__definition.json", "where to write the app definition")
		if err := flags.Parse(args[1:]); err != nil {
			return true, err
		}
		return true, writeDefinition(app, *output)
	}
	flags := flag.NewFlagSet("server", flag.ContinueOnError)
	defOut := flags.String("def-out", "", "write the app definition to this file before starting")
	// other flags belong to the application
	flags.Usage = func() {}
	flags.SetOutput(discard{})
	_ = flags.Parse(args)
	if *defOut != "" {
		return false, writeDefinition(app, *defOut)
	}
	return false, nil
}

type discard struct{}

func (discard) Write(p []byte) (int, error) { return len(p), nil }

func writeDefinition[T any](app *App[T], output string) error {
	def, err := app.AppDefinition()
	if err != nil {
		return err
	}
	return os.WriteFile(output, def, 0644)
}
