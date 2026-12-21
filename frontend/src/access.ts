export const minimumPasswordLength = 10;

export const permission = {
    manageAccounts: "accounts.manage",
    impersonateAccounts: "accounts.impersonate",
    manageSites: "sites.manage",
    viewReports: "reports.view",
    manageTickets: "tickets.manage",
    createTickets: "tickets.create",
};

export const auditPermissions = [permission.manageAccounts, permission.impersonateAccounts];
const adminPermissions = [...auditPermissions, permission.manageSites];

export function canAccessAdmin(permissions?: string[]): boolean {
    return adminPermissions.some((code) => permissions?.includes(code));
}
