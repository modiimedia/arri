package arriserver

import (
	"errors"
	arri "github.com/modiimedia/arri/languages/go/go-core"
	"reflect"
	"runtime"
	"strings"

	"github.com/iancoleman/strcase"
	"github.com/modiimedia/arri/languages/go/go-core/utils"
)

type AppDef struct {
	SchemaVersion string                        `key:"schemaVersion" json:"schemaVersion" `
	Info          arri.Option[AppDefInfo]       `key:"info" json:"info,omitempty" `
	Procedures    arri.OrderedMap[RpcDef]       `key:"procedures" json:"procedures" `
	Definitions   arri.OrderedMap[arri.TypeDef] `key:"definitions" json:"definitions"`
}

type AppDefInfo struct {
	Name        arri.Option[string] `key:"name" json:"name,omitempty"`
	Description arri.Option[string] `key:"description" json:"description,omitempty"`
	Version     arri.Option[string] `key:"version" json:"version,omitempty"`
}

type RpcDef struct {
	arri.Union `tagKey:"transport"`
	Http       *HttpRpcDef `tag:"http"`
}

const (
	HttpMethodGet    = "get"
	HttpMethodPost   = "post"
	HttpMethodPut    = "put"
	HttpMethodPatch  = "patch"
	HttpMethodDelete = "delete"
)

type HttpMethod = string

type HttpRpcDef struct {
	Path          string              `key:"path"`
	Method        HttpMethod          `key:"method"`
	IsEventStream arri.Option[bool]   `key:"isEventStream"`
	Params        arri.Option[string] `key:"params"`
	Response      arri.Option[string] `key:"response"`
	Description   arri.Option[string] `key:"description"`
	IsDeprecated  arri.Option[bool]   `key:"isDeprecated"`
}

type ArriHttpRpcOptions struct {
	Path          string
	Method        HttpMethod
	Description   string
	IsDeprecated  bool
	IsEventStream bool
}

func ToRpcDef(value interface{}, options ArriHttpRpcOptions) (*RpcDef, error) {
	fnName := rpcNameFromFunctionName(GetFunctionName(value))
	valueType := reflect.TypeOf(value)
	valueKind := valueType.Kind()
	if valueKind != reflect.Func {
		return nil, errors.ErrUnsupported
	}
	rawParams := valueType.In(0)
	params := arri.Some(rawParams.Name())
	hasParam := !utils.IsEmptyMessage(rawParams)
	if !hasParam {
		params = arri.None[string]()
	}
	rawResponse := valueType.Out(0)
	if rawResponse.Kind() == reflect.Pointer {
		rawResponse = rawResponse.Elem()
	}
	response := arri.Some(rawResponse.Name())
	hasResponse := !utils.IsEmptyMessage(rawResponse)
	if !hasResponse {
		response = arri.None[string]()
	}
	path := "/" + strcase.ToKebab(fnName)
	if len(options.Path) > 0 {
		path = options.Path
	}
	method := HttpMethodPost
	if len(options.Method) > 0 {
		method = strings.ToLower(options.Method)
	}
	var description = arri.None[string]()
	if len(options.Description) > 0 {
		description = arri.Some(options.Description)
	}
	var isDeprecated = arri.None[bool]()
	if options.IsDeprecated {
		isDeprecated = arri.Some(options.IsDeprecated)
	}
	var isEventStream = arri.None[bool]()
	if options.IsEventStream {
		isEventStream = arri.Some(options.IsEventStream)
	}
	return &RpcDef{
			Http: &HttpRpcDef{
				Path:          path,
				Method:        method,
				Params:        params,
				Response:      response,
				Description:   description,
				IsEventStream: isEventStream,
				IsDeprecated:  isDeprecated,
			},
		},
		nil
}

func GetFunctionName(i interface{}) string {
	return runtime.FuncForPC(reflect.ValueOf(i).Pointer()).Name()
}

func rpcNameFromFunctionName(name string) string {
	fnNameParts := strings.Split(name, ".")
	fnName := ""
	if len(fnNameParts) == 1 {
		fnName = fnNameParts[0]
	} else {
		for i := 0; i < len(fnNameParts); i++ {
			if i == 0 {
				continue
			}
			if len(fnName) == 0 {
				fnName += fnNameParts[i]
			} else {
				fnName += "." + fnNameParts[i]
			}
		}
	}
	return strcase.ToLowerCamel(fnName)
}
