import '@arrirpc/server';

declare module '@arrirpc/server' {
    interface RpcCall {
        foo?: string;
    }
}
