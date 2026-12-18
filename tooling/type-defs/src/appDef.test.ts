import { AppDefinition, createAppDefinition } from './appDef';
import { SchemaFormProperties } from './typeDef';

test('create app definition', () => {
    const SettingsParams: SchemaFormProperties = {
        properties: {
            userId: {
                type: 'string',
            },
        },
        metadata: {
            id: 'SettingsParams',
        },
    };
    const Settings: SchemaFormProperties = {
        properties: {
            colorScheme: {
                enum: ['SYSTEM', 'LIGHT', 'DARK'],
            },
        },
        metadata: {
            id: 'Settings',
        },
    };

    const result = createAppDefinition({
        procedures: {
            sayHello: {
                kind: 'unary',
            },
            createConnection: {
                kind: 'duplex_stream',
                input: {
                    properties: {
                        message: {
                            type: 'string',
                        },
                    },
                },
                output: {
                    properties: {
                        message: {
                            type: 'string',
                        },
                    },
                },
            },
            'utils.getSettings': {
                kind: 'unary',
                input: SettingsParams,
                output: Settings,
            },
        },
    });
    const expectedResult: AppDefinition = {
        schemaVersion: '0.1.0',
        procedures: {
            sayHello: {
                kind: 'unary',
                input: undefined,
                output: undefined,
            },
            createConnection: {
                kind: 'duplex_stream',
                input: 'CreateConnectionInput',
                output: 'CreateConnectionOutput',
            },
            'utils.getSettings': {
                kind: 'unary',
                input: 'SettingsParams',
                output: 'Settings',
            },
        },
        definitions: {
            CreateConnectionInput: {
                properties: {
                    message: {
                        type: 'string',
                    },
                },
            },
            CreateConnectionOutput: {
                properties: {
                    message: {
                        type: 'string',
                    },
                },
            },
            SettingsParams: {
                properties: {
                    userId: {
                        type: 'string',
                    },
                },
                metadata: {
                    id: 'SettingsParams',
                },
            },
            Settings: {
                properties: {
                    colorScheme: {
                        enum: ['SYSTEM', 'LIGHT', 'DARK'],
                    },
                },
                metadata: {
                    id: 'Settings',
                },
            },
        },
    };
    expect(JSON.parse(JSON.stringify(result))).toStrictEqual(
        JSON.parse(JSON.stringify(expectedResult)),
    );
});
