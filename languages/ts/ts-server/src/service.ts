import { isReservedRpcName, isValidRpcName } from '@arrirpc/core';

import { Middleware, MiddlewareChain } from './middleware';
import { Rpc } from './rpc';
import { type ArriWorker, defineWorker, type WorkerHandler } from './worker';

/**
 * Where a service's procedures and workers end up. Implemented by the app.
 */
export interface RpcRegistry {
    registerRpc(
        fullName: string,
        rpc: Rpc<any, any>,
        middleware: MiddlewareChain,
    ): void;
    registerWorker(worker: ArriWorker): void;
}

export interface Attachment {
    registry: RpcRegistry;
    /** The full name prefix, e.g. `users.admin`. Empty for the app itself. */
    prefix: string;
    middleware: MiddlewareChain;
}

/**
 * A group of procedures under a shared name prefix with its own middleware, like a nested router.
 *
 * ```ts
 * const users = new ArriService('users');
 * users.use(requireAuth);
 * users.rpc('getUser', getUser); // registered as "users.getUser"
 *
 * const admin = new ArriService('admin');
 * admin.use(requireAdmin);
 * admin.rpc('ban', ban); // "users.admin.ban". Runs the app's middleware, then requireAuth, then requireAdmin
 * users.service(admin);
 *
 * app.service(users);
 * ```
 *
 * Procedures, middleware, workers, and child services added after the service is attached to an
 * app still take effect. A service can only be added to one parent, once.
 */
export class ArriService {
    readonly name: string;
    private readonly rpcs = new Map<string, Rpc<any, any>>();
    private readonly middlewares: Middleware[] = [];
    private readonly services: ArriService[] = [];
    private readonly workers: ArriWorker[] = [];
    private hasParent = false;
    private attachment: Attachment | undefined;

    constructor(name: string) {
        if (
            !isValidRpcName(name) ||
            name.startsWith('.') ||
            name.endsWith('.') ||
            name.includes('..')
        ) {
            throw new Error(`"${name}" is not a valid service name`);
        }
        this.name = name;
    }

    /**
     * Runs for every procedure in this service and its child services, after the middleware of the
     * app and of any enclosing services.
     */
    use(middleware: Middleware): void {
        this.middlewares.push(middleware);
    }

    /**
     * Register a procedure. Its full name is the service's name, a dot, and `name`.
     */
    rpc<TIn, TOut>(name: string, rpc: Rpc<TIn, TOut>): void {
        if (this.rpcs.has(name)) {
            throw new Error(
                `An rpc named "${name}" is already registered in service "${this.name}"`,
            );
        }
        this.rpcs.set(name, rpc);
        if (this.attachment) this.register(this.attachment, name, rpc);
    }

    /**
     * Register a background worker, which runs while the app it's added to is running. See
     * {@link ArriWorker}.
     */
    registerWorker(worker: ArriWorker | WorkerHandler): void {
        const w = defineWorker(worker);
        this.workers.push(w);
        this.attachment?.registry.registerWorker(w);
    }

    /**
     * Nest a service inside this one. Its procedures are prefixed with this service's name too.
     */
    service(child: ArriService): void {
        child.claimParent(this.name);
        this.services.push(child);
        if (this.attachment) child.attach(this.attachment);
    }

    /**
     * @internal Called by the app (or a parent service) once this service has somewhere to register.
     */
    attach(parent: Attachment): void {
        if (this.attachment) {
            throw new Error(`Service "${this.name}" is already attached`);
        }
        const prefix = parent.prefix
            ? `${parent.prefix}.${this.name}`
            : this.name;
        if (isReservedRpcName(`${prefix}.`)) {
            throw new Error(
                `Service "${prefix}" uses the reserved "arri." prefix`,
            );
        }
        const attachment: Attachment = {
            registry: parent.registry,
            prefix,
            middleware: [...parent.middleware, this.middlewares],
        };
        this.attachment = attachment;
        for (const [name, rpc] of this.rpcs) {
            this.register(attachment, name, rpc);
        }
        for (const worker of this.workers)
            attachment.registry.registerWorker(worker);
        for (const child of this.services) child.attach(attachment);
    }

    /**
     * @internal
     */
    claimParent(parentName: string): void {
        if (this.hasParent) {
            throw new Error(
                `Service "${this.name}" already has a parent. It can't also be added to "${parentName}".`,
            );
        }
        this.hasParent = true;
    }

    private register(attachment: Attachment, name: string, rpc: Rpc<any, any>) {
        attachment.registry.registerRpc(
            `${attachment.prefix}.${name}`,
            rpc,
            attachment.middleware,
        );
    }
}

export function defineService(
    name: string,
    rpcs: Record<string, Rpc<any, any>> = {},
): ArriService {
    const service = new ArriService(name);
    for (const [key, rpc] of Object.entries(rpcs)) service.rpc(key, rpc);
    return service;
}
