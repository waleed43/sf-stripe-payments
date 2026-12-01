/**
 * Creates a Standard User with this project's permission set, so tests that use
 * USER_MODE / WITH USER_MODE prove the permission set grants everything the feature needs.
 */
@IsTest
public class TestUserFactory {
    public static User createUser(String permissionSetName) {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        User u = new User(
            Alias = 'tuser',
            Email = 'tuser' + unique + '@example.com',
            EmailEncodingKey = 'UTF-8',
            LastName = 'Tester',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            ProfileId = p.Id,
            TimeZoneSidKey = 'America/Los_Angeles',
            Username = 'tuser' + unique + '@example.com.portfolio'
        );
        // Setup-object DML in its own context avoids MIXED_DML_OPERATION errors
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
            if (permissionSetName != null) {
                PermissionSet ps = [
                    SELECT Id
                    FROM PermissionSet
                    WHERE Name = :permissionSetName
                    LIMIT 1
                ];
                insert new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id);
            }
        }
        return u;
    }
}
