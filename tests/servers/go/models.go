package main

import (
	"time"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

type ManuallyAddedModel struct {
	Hello string
}

type DeprecatedRpcParams struct {
	DeprecatedField string `arri:"deprecated"`
}

type DiscriminatorWithEmptyObject struct {
	Empty    *DiscriminatorWithEmptyObjectEmpty    `discriminator:"EMPTY"`
	NotEmpty *DiscriminatorWithEmptyObjectNotEmpty `discriminator:"NOT_EMPTY"`
}

// alias of an anonymous struct so the definition doesn't get an id, matching the ts test server

type DiscriminatorWithEmptyObjectEmpty = struct{}

// alias of an anonymous struct so the definition doesn't get an id, matching the ts test server

type DiscriminatorWithEmptyObjectNotEmpty = struct {
	Foo string
	Bar float64
	Baz bool
}

type DefaultPayload struct {
	Message string
}

type SendErrorParams struct {
	Code    string
	Message string
	Data    arri.Option[any]
}

type ObjectWithEveryType struct {
	Any        any
	Boolean    bool
	String     string
	Timestamp  time.Time
	Float32    float32
	Float64    float64
	Int8       int8
	Uint8      uint8
	Int16      int16
	Uint16     uint16
	Int32      int32
	Uint32     uint32
	Int64      int64
	Uint64     uint64
	Enumerator string `enum:"A,B,C"`
	Array      []bool
	Object     struct {
		String    string
		Boolean   bool
		Timestamp time.Time
	}
	Record        map[string]uint64
	UnionExternal struct {
		arri.Union
		Object *struct {
			Id      string
			Content string
		}
		Array             *[]string
		Boolean           *bool
		NullableTimestamp *arri.Nullable[time.Time] `tag:"nullable-timestamp"`
	}
	UnionInternal struct {
		arri.Union `tagKey:"shape"`
		Rectangle  *struct {
			Width  float64
			Height float64
		}
		Circle *struct {
			Radius float64
		}
	}
	UnionAdjacent struct {
		arri.Union `tagKey:"kind" valueKey:"data"`
		Object     *struct {
			Id      string
			Content string
		}
		Array             *[]string
		Boolean           *bool
		NullableTimestamp *arri.Nullable[time.Time] `tag:"nullable-timestamp"`
	}
	NestedObject struct {
		Id        string
		Timestamp time.Time
		Data      struct {
			Id        string
			Timestamp time.Time
			Data      struct {
				Id        string
				Timestamp time.Time
			}
		}
	}
	NestedArray [][]struct {
		Id        string
		Timestamp time.Time
	}
}

type ObjectWithEveryNullableType struct {
	Any        arri.Nullable[any]
	Boolean    arri.Nullable[bool]
	String     arri.Nullable[string]
	Timestamp  arri.Nullable[time.Time]
	Float32    arri.Nullable[float32]
	Float64    arri.Nullable[float64]
	Int8       arri.Nullable[int8]
	Uint8      arri.Nullable[uint8]
	Int16      arri.Nullable[int16]
	Uint16     arri.Nullable[uint16]
	Int32      arri.Nullable[int32]
	Uint32     arri.Nullable[uint32]
	Int64      arri.Nullable[int64]
	Uint64     arri.Nullable[uint64]
	Enumerator arri.Nullable[string] `enum:"A,B,C"`
	Array      arri.Nullable[[]arri.Nullable[bool]]
	Object     arri.Nullable[struct {
		String    arri.Nullable[string]
		Boolean   arri.Nullable[bool]
		Timestamp arri.Nullable[time.Time]
	}]
	Record        arri.Nullable[map[string]arri.Nullable[uint64]]
	UnionExternal arri.Nullable[struct {
		arri.Union
		Object *struct {
			Id      string
			Content string
		}
		Array             *[]string
		Boolean           *bool
		NullableTimestamp *arri.Nullable[time.Time] `tag:"nullable-timestamp"`
	}]
	UnionInternal arri.Nullable[struct {
		arri.Union `tagKey:"shape"`
		Rectangle  *struct {
			Width  float64
			Height float64
		}
		Circle *struct {
			Radius float64
		}
	}]
	UnionAdjacent arri.Nullable[struct {
		arri.Union `tagKey:"kind" valueKey:"data"`
		Object     *struct {
			Id      string
			Content string
		}
		Array             *[]string
		Boolean           *bool
		NullableTimestamp *arri.Nullable[time.Time] `tag:"nullable-timestamp"`
	}]
	NestedObject arri.Nullable[struct {
		Id        arri.Nullable[string]
		Timestamp arri.Nullable[time.Time]
		Data      arri.Nullable[struct {
			Id        arri.Nullable[string]
			Timestamp arri.Nullable[time.Time]
			Data      arri.Nullable[struct {
				Id        arri.Nullable[string]
				Timestamp arri.Nullable[time.Time]
			}]
		}]
	}]
	NestedArray arri.Nullable[[]arri.Nullable[[]arri.Nullable[struct {
		Id        arri.Nullable[string]
		Timestamp arri.Nullable[time.Time]
	}]]]
}

type ObjectWithKebabCaseKeys struct {
	CreatedAt     time.Time             `key:"created-at"`
	DisplayName   string                `key:"display-name"`
	EmailAddress  arri.Option[string]   `key:"email-address"`
	PhoneNumber   arri.Nullable[string] `key:"phone-number"`
	ExternalEvent arri.Nullable[struct {
		arri.Union
		UserCreated *struct {
			UserId string `key:"user-id"`
		} `tag:"user-created"`
		UserUpdated *struct {
			UserId string `key:"user-id"`
		} `tag:"user-updated"`
		UserDeleted *struct {
			UserId string `key:"user-id"`
		} `tag:"user-deleted"`
	}] `key:"external-event"`
	InternalEvent struct {
		arri.Union  `tagKey:"event-type"`
		UserCreated *struct {
			UserId string `key:"user-id"`
		} `tag:"user-created"`
		UserUpdated *struct {
			UserId    string                 `key:"user-id"`
			UpdatedAt arri.Option[time.Time] `key:"updated-at"`
		} `tag:"user-updated"`
	} `key:"internal-event"`
	AdjacentEvent struct {
		arri.Union  `tagKey:"event-type" valueKey:"event-data"`
		UserCreated *struct {
			UserId string `key:"user-id"`
		} `tag:"user-created"`
		UserUpdated *string `tag:"user-updated"`
	} `key:"adjacent-event"`
	IsAdmin arri.Option[bool] `key:"is-admin"`
}

type ObjectWithPascalCaseKeys struct {
	CreatedAt     time.Time             `key:"CreatedAt"`
	DisplayName   string                `key:"DisplayName"`
	EmailAddress  arri.Option[string]   `key:"EmailAddress"`
	PhoneNumber   arri.Nullable[string] `key:"PhoneNumber"`
	ExternalEvent arri.Nullable[struct {
		arri.Union
		UserCreated *struct {
			UserId string `key:"UserId"`
		} `tag:"UserCreated"`
		UserUpdated *struct {
			UserId string `key:"UserId"`
		} `tag:"UserUpdated"`
		UserDeleted *struct {
			UserId string `key:"UserId"`
		} `tag:"UserDeleted"`
	}] `key:"ExternalEvent"`
	InternalEvent struct {
		arri.Union  `tagKey:"EventType"`
		UserCreated *struct {
			UserId string `key:"UserId"`
		} `tag:"UserCreated"`
		UserUpdated *struct {
			UserId    string                 `key:"UserId"`
			UpdatedAt arri.Option[time.Time] `key:"UpdatedAt"`
		} `tag:"UserUpdated"`
	} `key:"InternalEvent"`
	AdjacentEvent struct {
		arri.Union  `tagKey:"EventType" valueKey:"EventData"`
		UserCreated *struct {
			UserId string `key:"UserId"`
		} `tag:"UserCreated"`
		UserUpdated *string `tag:"UserUpdated"`
	} `key:"AdjacentEvent"`
	IsAdmin arri.Option[bool] `key:"IsAdmin"`
}

type ObjectWithSnakeCaseKeys struct {
	CreatedAt     time.Time             `key:"created_at"`
	DisplayName   string                `key:"display_name"`
	EmailAddress  arri.Option[string]   `key:"email_address"`
	PhoneNumber   arri.Nullable[string] `key:"phone_number"`
	ExternalEvent arri.Nullable[struct {
		arri.Union
		UserCreated *struct {
			UserId string `key:"user_id"`
		} `tag:"user_created"`
		UserUpdated *struct {
			UserId string `key:"user_id"`
		} `tag:"user_updated"`
		UserDeleted *struct {
			UserId string `key:"user_id"`
		} `tag:"user_deleted"`
	}] `key:"external_event"`
	InternalEvent struct {
		arri.Union  `tagKey:"event_type"`
		UserCreated *struct {
			UserId string `key:"user_id"`
		} `tag:"user_created"`
		UserUpdated *struct {
			UserId    string                 `key:"user_id"`
			UpdatedAt arri.Option[time.Time] `key:"updated_at"`
		} `tag:"user_updated"`
	} `key:"internal_event"`
	AdjacentEvent struct {
		arri.Union  `tagKey:"event_type" valueKey:"event_data"`
		UserCreated *struct {
			UserId string `key:"user_id"`
		} `tag:"user_created"`
		UserUpdated *string `tag:"user_updated"`
	} `key:"adjacent_event"`
	IsAdmin arri.Option[bool] `key:"is_admin"`
}

type ObjectWithEveryOptionalType struct {
	Any        arri.Option[any]
	Boolean    arri.Option[bool]
	String     arri.Option[string]
	Timestamp  arri.Option[time.Time]
	Float32    arri.Option[float32]
	Float64    arri.Option[float64]
	Int8       arri.Option[int8]
	Uint8      arri.Option[uint8]
	Int16      arri.Option[int16]
	Uint16     arri.Option[uint16]
	Int32      arri.Option[int32]
	Uint32     arri.Option[uint32]
	Int64      arri.Option[int64]
	Uint64     arri.Option[uint64]
	Enumerator arri.Option[string] `enum:"A,B,C"`
	Array      arri.Option[[]bool]
	Object     arri.Option[struct {
		String    string
		Boolean   bool
		Timestamp time.Time
	}]
	Record        arri.Option[map[string]uint64]
	UnionExternal arri.Option[struct {
		arri.Union
		Object *struct {
			Id      string
			Content string
		}
		Array             *[]string
		Boolean           *bool
		NullableTimestamp *arri.Nullable[time.Time] `tag:"nullable-timestamp"`
	}]
	UnionInternal arri.Option[struct {
		arri.Union `tagKey:"shape"`
		Rectangle  *struct {
			Width  float64
			Height float64
		}
		Circle *struct {
			Radius float64
		}
	}]
	UnionAdjacent arri.Option[struct {
		arri.Union `tagKey:"kind" valueKey:"data"`
		Object     *struct {
			Id      string
			Content string
		}
		Array             *[]string
		Boolean           *bool
		NullableTimestamp *arri.Nullable[time.Time] `tag:"nullable-timestamp"`
	}]
	NestedObject arri.Option[struct {
		Id        string
		Timestamp time.Time
		Data      struct {
			Id        string
			Timestamp time.Time
			Data      struct {
				Id        string
				Timestamp time.Time
			}
		}
	}]
	NestedArray arri.Option[[][]struct {
		Id        string
		Timestamp time.Time
	}]
}

type RecursiveObject struct {
	Left  *RecursiveObject
	Right *RecursiveObject
	Value string
}

type RecursiveUnionExternal struct {
	arri.Union
	Child    *RecursiveUnionExternal
	Children *[]RecursiveUnionExternal `description:"an array of child nodes"`
	Text     *string                   `description:"Text node"`
	Shape    *struct {
		Width  float64
		Height float64
		Color  string
	} `description:"Shape node"`
}

type RecursiveUnionInternal struct {
	arri.Union `tagKey:"kind"`
	Child      *struct {
		Data RecursiveUnionInternal
	}
	Children *struct {
		Data []RecursiveUnionInternal `description:"an array of child nodes"`
	}
	Text *struct {
		Data string `description:"Text node"`
	}
	Shape *struct {
		Data struct {
			Width  float64
			Height float64
			Color  string
		} `description:"Shape node"`
	}
}

type RecursiveUnionAdjacent struct {
	arri.Union `tagKey:"kind" valueKey:"data"`
	Child      *RecursiveUnionAdjacent
	Children   *[]RecursiveUnionAdjacent `description:"an array of child nodes"`
	Text       *string                   `description:"Text node"`
	Shape      *struct {
		Width  float64
		Height float64
		Color  string
	} `description:"Shape node"`
}

type UnionInternalGetRequest struct {
	arri.Union `tagKey:"kind"`
	WithFields *struct {
		String         string
		NullableString arri.Nullable[string]
		Float64        float64
		Int64          int64
		Boolean        bool
		Timestamp      time.Time
		NullableEnum   arri.Nullable[string] `enum:"A,B"`
		OptionalString arri.Option[string]
	} `tag:"with-fields"`
	Empty *struct{}
}

type UnionVariantShapes struct {
	Internal struct {
		arri.Union  `tagKey:"kind"`
		Empty       *struct{}
		AllOptional *struct {
			First  arri.Option[string]
			Second arri.Option[int32]
		} `tag:"all-optional"`
		Mixed *struct {
			Required string
			Nullable arri.Nullable[string]
			Optional arri.Option[string]
		}
		Nested *struct {
			Array  []struct{ Id string }
			Record map[string]int64
			Object struct{ Timestamp time.Time }
		}
	}
	External struct {
		arri.Union
		Empty       *struct{}
		AllOptional *struct {
			First  arri.Option[string]
			Second arri.Option[int32]
		} `tag:"all-optional"`
		Mixed *struct {
			Required string
			Nullable arri.Nullable[string]
			Optional arri.Option[string]
		}
	}
	Adjacent struct {
		arri.Union  `tagKey:"kind" valueKey:"data"`
		Empty       *struct{}
		AllOptional *struct {
			First  arri.Option[string]
			Second arri.Option[int32]
		} `tag:"all-optional"`
		Mixed *struct {
			Required string
			Nullable arri.Nullable[string]
			Optional arri.Option[string]
		}
	}
}

type UnionVariantTypes struct {
	External struct {
		arri.Union
		String         *string
		Int64          *int64
		Uint64         *uint64
		Float64        *float64
		Enumerator     *string `enum:"A,B"`
		Record         *map[string]string
		Any            *any
		NullableString *arri.Nullable[string]
		NullableArray  *arri.Nullable[[]string]
		ExternalUnion  *struct {
			arri.Union
			Text *string
		}
		InternalUnion *struct {
			arri.Union `tagKey:"shape"`
			Circle     *struct{ Radius float64 }
		}
		AdjacentUnion *struct {
			arri.Union `tagKey:"kind" valueKey:"data"`
			Text       *string
		}
		Class   *string
		Default *string
	}
	Adjacent struct {
		arri.Union     `tagKey:"kind" valueKey:"data"`
		String         *string
		Int64          *int64
		Uint64         *uint64
		Float64        *float64
		Enumerator     *string `enum:"A,B"`
		Record         *map[string]string
		Any            *any
		NullableString *arri.Nullable[string]
		NullableArray  *arri.Nullable[[]string]
		ExternalUnion  *struct {
			arri.Union
			Text *string
		}
		InternalUnion *struct {
			arri.Union `tagKey:"shape"`
			Circle     *struct{ Radius float64 }
		}
		AdjacentUnion *struct {
			arri.Union `tagKey:"kind" valueKey:"data"`
			Text       *string
		}
		Class   *string
		Default *string
	}
	Internal struct {
		arri.Union `tagKey:"kind"`
		Class      *struct {
			For     string
			Default string
		}
		Default *struct {
			Class         string
			InternalUnion struct {
				arri.Union `tagKey:"shape"`
				Circle     *struct{ Radius float64 }
			}
			AdjacentUnion struct {
				arri.Union `tagKey:"kind" valueKey:"data"`
				Text       *string
			}
			ExternalUnion struct {
				arri.Union
				Text *string
			}
		}
	}
}

type AutoReconnectParams struct {
	MessageCount uint8
}

type AutoReconnectResponse struct {
	Count   uint8
	Message string
}

type StreamLargeObjectsResponse struct {
	Numbers []float64
	Objects []struct {
		Id    string
		Name  string
		Email string
	}
}

type ChatMessageParams struct {
	ChannelId string
}

type ChatMessage struct {
	arri.DiscriminatorKey `discriminatorKey:"messageType"`
	*ChatMessageText      `discriminator:"TEXT"`
	*ChatMessageImage     `discriminator:"IMAGE"`
	*ChatMessageUrl       `discriminator:"URL"`
}

// alias of an anonymous struct so the definition doesn't get an id, matching the ts test server

type ChatMessageText = struct {
	Id        string
	ChannelId string
	UserId    string
	Date      time.Time
	Text      string
}

// alias of an anonymous struct so the definition doesn't get an id, matching the ts test server

type ChatMessageImage = struct {
	Id        string
	ChannelId string
	UserId    string
	Date      time.Time
	Image     string
}

// alias of an anonymous struct so the definition doesn't get an id, matching the ts test server

type ChatMessageUrl = struct {
	Id        string
	ChannelId string
	UserId    string
	Date      time.Time
	Url       string
}

type StreamRetryWithNewCredentialsResponse struct {
	Message string
}

type UsersWatchUserParams = struct {
	UserId string
}

// alias of an anonymous struct so the definition doesn't get an id, matching the ts test server

type UsersWatchUserResponse = struct {
	Id                  string
	Role                string                   `enum:"standard,admin"`
	Photo               arri.Nullable[UserPhoto] `description:"A profile picture"`
	CreatedAt           time.Time
	NumFollowers        int32
	Settings            UserSettings
	RecentNotifications []UsersWatchUserResponseRecentNotificationsElement
	Bookmarks           map[string]struct {
		PostId string
		UserId string
	}
	Bio        arri.Option[string]
	Metadata   map[string]any
	RandomList []any
}

type UserPhoto struct {
	Url         string
	Width       float64
	Height      float64
	Bytes       int64
	Nanoseconds uint64 `description:"When the photo was last updated in nanoseconds"`
}

// alias of an anonymous struct so the definition doesn't get an id, matching the ts test server

type UsersWatchUserResponseRecentNotificationsElement = struct {
	arri.DiscriminatorKey `discriminatorKey:"notificationType"`
	PostLike              *struct {
		PostId string
		UserId string
	} `discriminator:"POST_LIKE"`
	PostComment *struct {
		PostId      string
		UserId      string
		CommentText string
	} `discriminator:"POST_COMMENT"`
}

type UserSettings struct {
	NotificationsEnabled bool
	PreferredTheme       string `enum:"dark-mode,light-mode,system"`
}
